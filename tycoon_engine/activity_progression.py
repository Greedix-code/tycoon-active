"""Chronological character progression, using the time planner's in-memory boundaries.

A continuous method supplies exact deltas per unit of scheduled activity progress.
At integer-tick resolution only affordable whole ticks are performed. Rate steps
and modifier expiries split intervals; depleted work halts, never claims completion.
All writes are deferred to the shared transaction.
"""
from collections import defaultdict
from math import ceil, floor
from uuid import uuid5

from .persistence import StateError, canonical, digest
from .progression import (NUMERIC, check_value, definitions, exact, read, snapshot,
                          transition, persist_transition, apply_changes)

CONTINUOUS="@continuous"
from .advancement_rate import rate_band,guided_multiplier


def methods(package):
    defs,effects=definitions(package)
    if CONTINUOUS in effects:
        raise StateError("reserved internal effect identity")
    result=package.configuration["progression"].get("methods",{})
    for method in result.values():
        if not method.get("rates"):
            raise StateError("empty continuous method")
        for k,v in method["rates"].items():
            if k not in defs or defs[k]["kind"] not in NUMERIC:
                raise StateError("invalid continuous definition")
            exact(v)
        policy=method.get("rate_policy")
        if policy is not None:
            from collections.abc import Mapping
            if (not isinstance(policy,Mapping) or set(policy)!={"kind","definition","outputs"}
                or policy["kind"] not in ("learning","conditioning","cultivation")
                or policy["definition"] not in defs or defs[policy["definition"]]["kind"]!="attribute"
                or not policy["outputs"] or len(set(policy["outputs"]))!=len(policy["outputs"])
                or method.get("steps")):
                raise StateError("invalid dynamic advancement policy")
            expected={"learning":"skill","conditioning":"attribute","cultivation":"resource"}[policy["kind"]]
            if any(k not in method["rates"] or defs[k]["kind"]!=expected
                   or exact(method["rates"][k])<=0 for k in policy["outputs"]):
                raise StateError("invalid dynamic advancement outputs")
            if policy["kind"]=="conditioning" and tuple(policy["outputs"])!=(policy["definition"],):
                raise StateError("conditioning policy must target its own base attribute")
        guided=method.get("system_guided",False)
        if type(guided) is not bool or (guided and (not policy or policy["kind"] not in ("learning","cultivation"))):
            raise StateError("invalid guided advancement method")
        for step in method.get("steps",()):
            if step["definition"] not in defs or defs[step["definition"]]["kind"] not in NUMERIC:
                raise StateError("invalid continuous threshold")
            exact(step["at"])
            if exact(step["multiplier"])<=0:
                raise StateError("continuous multiplier must be positive")
    return defs,result


class Timeline:
    def __init__(self,conn,binding,request_id,package,*,host_projection=None):
        self.conn,self.binding,self.request_id,self.package=conn,binding,request_id,package
        self.completions={r["activity_id"]:r for r in conn.execute(
            "SELECT * FROM tycoon.activity_progression").fetchall()}
        self.continuous={r["activity_id"]:r for r in conn.execute(
            "SELECT * FROM tycoon.continuous_progression").fetchall()}
        self.defs,self.methods=methods(package) if self.continuous else ({},{})
        self.states={}
        self.applications=[]
        self.changes=[]
        self.intervals=[]
        self.cultivation_crossings=[]
        self.writes=[]
        self.sources=set()
        self.host_projection=host_projection
        self.guided_host=None
        from .host_earned import EarnedPlan
        self.earned=EarnedPlan(conn,binding,request_id,package,host_projection)
        from .milestones import MilestonePlan
        self.milestones=MilestonePlan(conn,binding,request_id,package)

    def state(self,actor,tick):
        if actor not in self.states:
            self.states[actor]=read(self.conn,self.package,actor,tick)
        return self.states[actor]

    def record(self,actor,effect,source,tick,before,after,ranks):
        if source in self.sources or self.conn.execute(
            "SELECT 1 FROM tycoon.progression_application WHERE source_id=%s",(source,)).fetchone():
            raise StateError("activity progression already applied")
        self.sources.add(source)
        self.states[actor]=after
        self.applications.append({"source_id":str(source),"actor_id":actor,"effect_id":effect,"tick":tick})
        self.changes.extend({"source_id":str(source),"actor_id":actor,**r} for r in ranks)
        self.writes.append((self.request_id,actor,effect,source,tick,before,after))

    def complete(self,ids,tick):
        for identity in sorted(ids):
            row=self.completions.get(identity)
            if row is None:
                continue
            actor,effect=row["actor_id"],row["effect_id"]
            source=uuid5(self.binding["campaign_id"],canonical(["activity_progression",identity,tick]))
            before=self.state(actor,tick)
            after,ranks=transition(self.package,before,effect,source,tick)
            self.record(actor,effect,source,tick,before,after,ranks)
            _,writes=self.milestones.source(actor,effect,source,tick,after)
            for args in writes:
                self.record(*args)

    def rates(self,state,excluded=()):
        # Return individual contributions and per-actor aggregate slopes.
        entries={}
        totals=defaultdict(lambda:defaultdict(lambda:exact(0)))
        for a in state.activities:
            if a.halted or a.id in excluded or a.id not in self.continuous or not a.start<=state.tick<a.end:
                continue
            row=self.continuous[a.id]
            actor=row["actor_id"]
            method=self.methods.get(row["method_id"])
            if method is None:
                raise StateError("unknown continuous method")
            current=self.state(actor,state.tick)
            values=snapshot(self.package,current,state.tick)["effective"]
            multiplier=a.rate
            for step in method.get("steps",()):
                if exact(values[step["definition"]])>=exact(step["at"]):
                    multiplier*=exact(step["multiplier"])
            rates={k:exact(v)*multiplier for k,v in method["rates"].items()}
            policy=method.get("rate_policy")
            if policy:
                source=current[0] if policy["kind"]=="conditioning" else values
                factor,_,_=rate_band(policy["kind"],source[policy["definition"]])
                for key in policy["outputs"]:
                    rates[key]*=factor
            if method.get("system_guided",False):
                from .host import config as host_config,read as host_read
                if host_config(self.package) is None:
                    raise StateError("guided mastery requires an active host")
                if self.guided_host is None:
                    self.guided_host=host_read(self.conn,self.package,actor)
                h=self.guided_host
                if h["status"]!="active" or h["actor_id"]!=actor:
                    raise StateError("guided mastery requires an active host")
                if self.earned.actor==actor:
                    h=self.earned.current
                factor=guided_multiplier(policy["kind"],int(h["level"]),int(h["evolution"]))
                for key in policy["outputs"]:
                    rates[key]*=factor
            entries[a.id]=(actor,method,rates)
            for k,v in rates.items():
                totals[actor][k]+=v
        return entries,totals

    def cultivation_halts(self,state):
        from .breakthrough import rules,eligible
        halted=[]
        entries,_=self.rates(state)
        for identity,(actor,method,rates) in entries.items():
            current=self.state(actor,state.tick)
            capacity=method.get("recovery_capacity")
            if capacity:
                reserve=next(iter(method["rates"]))
                if exact(current[0][reserve])>=exact(current[0][capacity]):
                    halted.append(identity)
                continue
            policy=method.get("rate_policy",{})
            if policy.get("kind")!="cultivation":
                continue
            current=self.state(actor,state.tick)
            for rule in rules(self.package).values():
                t=rule.get("cultivation")
                if t and t["refinement"] in policy["outputs"] and rates[t["refinement"]]>0 and eligible(current,rule):
                    halted.append(identity)
                    break
        return sorted(halted)

    def blocked(self,state):
        excluded=set()
        while True:
            entries,totals=self.rates(state,excluded)
            failed=set()
            for actor,rates in totals.items():
                values=self.state(actor,state.tick)[0]
                for k,v in rates.items():
                    d=self.defs[k]
                    future=exact(values[k])+v
                    direction=(-1 if "min" in d and future<exact(d["min"]) else
                               1 if "max" in d and future>exact(d["max"]) else 0)
                    if direction:
                        failed.update(i for i,(owner,_,deltas) in entries.items()
                                      if actor==owner and deltas.get(k,0)*direction>0)
            if not failed:
                return sorted(excluded)
            if failed<=excluded:
                raise StateError("cannot resolve continuous constraint")
            excluded.update(failed)

    def limit(self,state,boundary):
        tick=state.tick
        for a in state.activities:
            if not a.halted and a.id in self.continuous and tick<a.start<boundary:
                boundary=a.start
        entries,totals=self.rates(state)
        for actor,rates in totals.items():
            current=self.state(actor,tick)
            values=current[0]
            for m in current[1].values():
                if tick<m["expires_tick"]<boundary:
                    boundary=m["expires_tick"]
            for k,v in rates.items():
                base=exact(values[k])
                d=self.defs[k]
                if actor==self.earned.actor and d["kind"]=="skill" and v>0:
                    for rank in d.get("ranks",()):
                        threshold=exact(rank["at"])
                        if base<threshold:
                            boundary=min(boundary,tick+ceil((threshold-base)/v))
                            break
                if v<0 and "min" in d:
                    boundary=min(boundary,tick+floor((base-exact(d["min"]))/(-v)))
                elif v>0 and "max" in d:
                    boundary=min(boundary,tick+floor((exact(d["max"])-base)/v))
            from .breakthrough import cultivation_boundaries
            for owner,method,_ in entries.values():
                if owner!=actor:
                    continue
                capacity=method.get("recovery_capacity")
                if capacity:
                    reserve=next(iter(method["rates"]))
                    remaining=exact(values[capacity])-exact(values[reserve])
                    if remaining>0 and rates[reserve]>0:
                        boundary=min(boundary,tick+ceil(remaining/rates[reserve]))
                if method.get("rate_policy",{}).get("kind")!="cultivation":
                    continue
                for key in method["rate_policy"]["outputs"]:
                    slope=rates[key]
                    if slope>0:
                        for threshold in cultivation_boundaries(self.package,current,key):
                            if exact(values[key])<threshold:
                                boundary=min(boundary,tick+ceil((threshold-exact(values[key]))/slope))
            effective=snapshot(self.package,current,tick)["effective"]
            for owner,method,_ in entries.values():
                if owner!=actor:
                    continue
                policy=method.get("rate_policy")
                if policy:
                    key=policy["definition"]
                    value=exact(values[key] if policy["kind"]=="conditioning" else effective[key])
                    _,lower,upper=rate_band(policy["kind"],value)
                    slope=rates.get(key,0)
                    if slope>0:
                        boundary=min(boundary,tick+ceil((upper-value)/slope))
                    elif slope<0 and lower is not None:
                        boundary=min(boundary,tick+floor((value-lower)/(-slope))+1)
                for step in method.get("steps",()):
                    k=step["definition"]
                    value,threshold,slope=exact(effective[k]),exact(step["at"]),rates.get(k,0)
                    if slope>0 and value<threshold:
                        boundary=min(boundary,tick+ceil((threshold-value)/slope))
                    elif slope<0 and value>=threshold:
                        boundary=min(boundary,tick+floor((value-threshold)/(-slope))+1)
        return boundary

    def accrue(self,state,boundary):
        entries,totals=self.rates(state)
        for actor,rates in sorted(totals.items()):
            before=self.state(actor,state.tick)
            values,modifiers,grants=before
            after_values=values.copy()
            recovery_caps={next(iter(m["rates"])):m["recovery_capacity"]
                           for owner,m,_ in entries.values() if owner==actor and m.get("recovery_capacity")}
            for k,v in rates.items():
                result=exact(values[k])+v*(boundary-state.tick)
                if k in recovery_caps and v>0:
                    result=min(result,exact(values[recovery_caps[k]]))
                check_value(self.defs[k],result)
                after_values[k]=str(result)
            if after_values==values:
                continue
            after=(after_values,modifiers,grants)
            from .breakthrough import cultivation_minor_changes, rules
            crossings=[]
            from uuid import NAMESPACE_OID
            outputs={k for owner,method,_ in entries.values() if owner==actor and method.get("rate_policy",{}).get("kind")=="cultivation" for k in method["rate_policy"]["outputs"]}
            for k in sorted(outputs):
                if exact(after[0][k])>exact(before[0][k]):
                    changes=cultivation_minor_changes(self.package,after,k)
                    if changes:
                        opening=after
                        after,_=apply_changes(self.package,after,changes,NAMESPACE_OID,boundary)
                        for rule in rules(self.package).values():
                            t=rule.get("cultivation")
                            if (t and t["refinement"]==k and
                                exact(opening[0][t["realm"]])==t["index"]):
                                start=int(exact(opening[0][t["stage"]]))
                                end=int(exact(after[0][t["stage"]]))
                                for stage in (3*(t["index"]-1)+2,3*(t["index"]-1)+3):
                                    if start<stage<=end:
                                        crossings.append((t["realm"],"minor",stage))
            old=snapshot(self.package,before,state.tick)["ranks"]
            new=snapshot(self.package,after,boundary)["ranks"]
            ranks=[{"definition":k,"before":old.get(k),"after":new.get(k)}
                   for k in sorted(set(old)|set(new)) if old.get(k)!=new.get(k)]
            activities=sorted(i for i,(owner,_,_) in entries.items() if owner==actor)
            interval={"actor_id":actor,"start":state.tick,"end":boundary,"activities":activities}
            source=uuid5(self.binding["campaign_id"],canonical(["continuous",interval]))
            self.intervals.append({"source_id":str(source),**interval})
            self.record(actor,CONTINUOUS,source,boundary,before,after,ranks)
            self.earned.cross(actor,source,boundary,before,after,self.defs)
            self.cultivation_crossings.extend({"source_id":str(source),"crossing":list(c)}
                                              for c in crossings)
            self.earned.cultivation(actor,source,boundary,crossings)

    def result(self,end_tick):
        if not self.writes:
            return None,None
        actors={r["actor_id"] for r in self.applications}
        summary={"applications":self.applications,"rank_changes":self.changes,
                 "intervals":self.intervals,
                 "state_digests":{actor:digest(canonical(snapshot(self.package,self.states[actor],end_tick)))
                                  for actor in sorted(actors)}}
        if self.cultivation_crossings:
            summary["cultivation_crossings"]=self.cultivation_crossings
        def apply():
            for args in self.writes:
                persist_transition(self.conn,*args)
            self.milestones.apply()
        return summary,apply


def verify(conn,binding,op,package):
    summary=op["receipt"]["progression"]
    rows=conn.execute("""SELECT source_id,actor_id,effect_id,tick
        FROM tycoon.progression_application WHERE request_id=%s""",(op["request_id"],)).fetchall()
    actual=[{**r,"source_id":str(r["source_id"])} for r in rows]
    key=lambda r:r["source_id"]
    if sorted(actual,key=key)!=sorted(summary["applications"],key=key):
        raise StateError("activity progression verification failed")
    expected=[]
    completions=[e for e in op["receipt"]["occurrences"] if e["kind"]=="activity_completed"]
    bindings={r["activity_id"]:r for r in conn.execute(
        "SELECT * FROM tycoon.activity_progression WHERE activity_id=ANY(%s)",
        ([e["source"] for e in completions],)).fetchall()}
    for e in completions:
        row=bindings.get(e["source"])
        if row:
            expected.append({"source_id":str(uuid5(binding["campaign_id"],
                canonical(["activity_progression",e["source"],e["tick"]]))),
                "actor_id":row["actor_id"],"effect_id":row["effect_id"],"tick":e["tick"]})
    for interval in summary["intervals"]:
        terms={k:v for k,v in interval.items() if k!="source_id"}
        source=str(uuid5(binding["campaign_id"],canonical(["continuous",terms])))
        if source!=interval["source_id"] or not 0<=terms["start"]<terms["end"]<=binding["tick"]:
            raise StateError("continuous interval verification failed")
        activities=conn.execute("""SELECT a.id,a.start_tick,a.end_tick,p.actor_id
            FROM tycoon.activity a JOIN tycoon.continuous_progression p ON p.activity_id=a.id
            WHERE a.id=ANY(%s)""",(terms["activities"],)).fetchall()
        if (len(activities)!=len(terms["activities"]) or not activities
            or any(r["actor_id"]!=terms["actor_id"] or r["start_tick"]>terms["start"]
                   or r["end_tick"]<terms["end"] for r in activities)):
            raise StateError("continuous activity verification failed")
        expected.append({"source_id":source,"actor_id":terms["actor_id"],
                         "effect_id":CONTINUOUS,"tick":terms["end"]})
    from .milestones import verify_sources
    expected+=verify_sources(conn,binding,op,package,[r for r in summary['applications'] if r['source_id'] in {e['source_id'] for e in expected}])
    if sorted(expected,key=key)!=sorted(actual,key=key):
        raise StateError("activity progression source verification failed")
    states={actor:digest(canonical(snapshot(package,read(conn,package,actor,binding["tick"]),binding["tick"])))
            for actor in sorted({r["actor_id"] for r in actual})}
    if states!=summary["state_digests"]:
        raise StateError("activity progression verification failed")
