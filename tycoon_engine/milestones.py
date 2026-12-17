"""One-time configured mission and achievement progression.

Count completed source applications, not elapsed segments or reward children.
Mission acceptance is explicit; achievement tracking starts automatically.
Fixed completion benefits use the authoritative progression transition path.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5

from .persistence import Context,StateError,canonical
from .progression import definitions,read,text,transition,persist_transition
from .time_store import _payload


def rules(package):
    if "system" not in package.capabilities:
        return {}
    result=package.configuration["system"].get("milestones",{})
    if not result:
        return {}
    _,effects=definitions(package)
    reserved={r["effect"] for r in package.configuration["progression"].get("breakthroughs",{}).values()}
    for k,r in result.items():
        text(k)
        if (r["kind"] not in ("mission","achievement") or r["trigger"] not in effects
            or r["reward"] not in effects or r["reward"] in reserved
            or type(r["count"]) is not int or r["count"]<=0):
            raise StateError("invalid milestone rule")
    return result


def public(row):
    return {k:(str(v) if isinstance(v,UUID) else v) for k,v in row.items()
            if k in ("actor_id","rule_id","kind","status","progress","reward_source")}


def view(conn,package,actor):
    package.require("system")
    text(actor)
    configured=rules(package)
    rows=conn.execute("SELECT * FROM tycoon.milestone WHERE actor_id=%s ORDER BY rule_id",(actor,)).fetchall()
    return [{**public(r),"target":configured[r["rule_id"]]["count"]} for r in rows]


@dataclass(frozen=True)
class MissionDecision:
    context: Context
    actor_id: str
    rule_id: str
    decision: str
    authority_ref: str

    def payload(self):
        if self.decision not in ("offer","accept","decline"):
            raise StateError("invalid mission decision")
        return _payload(self,"mission_decision",actor_id=text(self.actor_id),
                        rule_id=text(self.rule_id),decision=self.decision)


def plan_decision(conn,binding,request,package):
    rule=rules(package).get(request.rule_id)
    if not rule or rule["kind"]!="mission":
        raise StateError("unknown configured mission")
    read(conn,package,request.actor_id,binding["tick"])
    row=conn.execute("SELECT * FROM tycoon.milestone WHERE actor_id=%s AND rule_id=%s",
                     (request.actor_id,request.rule_id)).fetchone()
    if request.decision=="offer":
        if row:
            raise StateError("mission already offered")
        status="offered"
    else:
        if not row or row["status"]!="offered":
            raise StateError("mission not awaiting decision")
        status="active" if request.decision=="accept" else "declined"
    result=dict(actor_id=request.actor_id,rule_id=request.rule_id,kind="mission",
                status=status,progress=0,reward_source=None)
    def apply():
        if request.decision=="offer":
            conn.execute("""INSERT INTO tycoon.milestone
                (actor_id,rule_id,kind,status,progress,updated_request)
                VALUES (%s,%s,'mission','offered',0,%s)""",
                (request.actor_id,request.rule_id,request.context.request_id))
        else:
            conn.execute("""UPDATE tycoon.milestone SET status=%s,updated_request=%s
                WHERE actor_id=%s AND rule_id=%s""",
                (status,request.context.request_id,request.actor_id,request.rule_id))
    return binding["tick"],True,{"kind":"mission_decision","mission":result},apply


def verify_decision(conn,binding,op,data,package):
    row=conn.execute("SELECT * FROM tycoon.milestone WHERE actor_id=%s AND rule_id=%s",
                     (data["actor_id"],data["rule_id"])).fetchone()
    status={"offer":"offered","accept":"active","decline":"declined"}[data["decision"]]
    if (not row or row["updated_request"]!=op["request_id"] or row["kind"]!="mission"
        or row["status"]!=status or row["progress"]!=0 or row["reward_source"] is not None
        or public(row)!=op["receipt"]["mission"]):
        raise StateError("mission decision verification failed")


class MilestonePlan:
    def __init__(self,conn,binding,request_id,package):
        self.conn,self.binding,self.request_id,self.package=conn,binding,request_id,package
        self.rules=rules(package)
        self.rows={}
        self.changed={}
        self.evidence=[]
        self.children=[]
        from .evolution import EvolutionPlan
        self.evolution=EvolutionPlan(conn,binding,request_id,package)

    def source(self,actor,effect,source,tick,state):
        writes=[]
        for rule_id,rule in sorted(self.rules.items()):
            if rule["trigger"]!=effect:
                continue
            key=(actor,rule_id)
            if key not in self.rows:
                row=self.conn.execute("SELECT * FROM tycoon.milestone WHERE actor_id=%s AND rule_id=%s",key).fetchone()
                self.rows[key]=row or (dict(actor_id=actor,rule_id=rule_id,kind="achievement",
                    status="active",progress=0,reward_source=None) if rule["kind"]=="achievement" else None)
            row=self.rows[key]
            if row is None or row["status"]!="active":
                continue
            if self.conn.execute("SELECT 1 FROM tycoon.milestone_evidence WHERE actor_id=%s AND rule_id=%s AND source_id=%s",(*key,source)).fetchone() or (*key,source) in self.evidence:
                raise StateError("milestone source already credited")
            row={**row,"progress":row["progress"]+1}
            self.evidence.append((*key,source))
            if row["progress"]==rule["count"]:
                identity=uuid5(self.binding["campaign_id"],canonical(["milestone",*key]))
                after,ranks=transition(self.package,state,rule["reward"],identity,tick)
                writes.append((actor,rule["reward"],identity,tick,state,after,ranks))
                self.children.append({"actor_id":actor,"effect_id":rule["reward"],"source_id":str(identity),"tick":tick})
                state=after
                row.update(status="completed",reward_source=identity)
                state,stage_writes=self.evolution.complete(actor,rule_id,identity,tick,state)
                writes.extend(stage_writes)
                self.children.extend({"actor_id":a,"effect_id":e,"source_id":str(s),"tick":t}
                                     for a,e,s,t,*_ in stage_writes)
            elif row["progress"]>rule["count"]:
                raise StateError("milestone count exceeds target")
            self.rows[key]=self.changed[key]=row
        return state,writes

    def summary(self):
        from .evolution import public as stage_public
        return {"evolution":[stage_public(r) for r in self.evolution.rows],
                "milestones":[public(r) for _,r in sorted(self.changed.items())],
                "evidence":[{"actor_id":a,"rule_id":r,"source_id":str(s)} for a,r,s in self.evidence],
                "children":self.children}

    def apply(self):
        for key,row in sorted(self.changed.items()):
            self.conn.execute("""INSERT INTO tycoon.milestone
                (actor_id,rule_id,kind,status,progress,updated_request,reward_source)
                VALUES (%s,%s,%s,%s,%s,%s,%s) ON CONFLICT(actor_id,rule_id) DO UPDATE
                SET status=excluded.status,progress=excluded.progress,updated_request=excluded.updated_request,
                    reward_source=excluded.reward_source""",
                (*key,row["kind"],row["status"],row["progress"],self.request_id,row["reward_source"]))
        with self.conn.cursor() as cur:
            cur.executemany("INSERT INTO tycoon.milestone_evidence VALUES (%s,%s,%s,%s)",
                            [(*e,self.request_id) for e in self.evidence])
        self.evolution.apply()


def verify_sources(conn,binding,op,package,primary):
    """Verify affected counts, actual qualifying sources and delivered benefits."""
    configured=rules(package)
    summary=op["receipt"].get("milestone_progress",{"milestones":[],"evidence":[],"children":[]})
    rows=conn.execute("SELECT * FROM tycoon.milestone WHERE updated_request=%s ORDER BY actor_id,rule_id",
                      (op["request_id"],)).fetchall()
    evidence=conn.execute("""SELECT actor_id,rule_id,source_id FROM tycoon.milestone_evidence
        WHERE request_id=%s""",(op["request_id"],)).fetchall()
    actual=[{**e,"source_id":str(e["source_id"])} for e in evidence]
    key=lambda e:(e["actor_id"],e["rule_id"],e["source_id"])
    if [public(r) for r in rows]!=summary["milestones"] or sorted(actual,key=key)!=sorted(summary["evidence"],key=key):
        raise StateError("milestone verification failed")
    source_order={s["source_id"]:i for i,s in enumerate(primary)}
    completions=[]
    children=[]
    expected=[]
    # Reconstruct whether each configured rule could have accepted this source.
    for actor in sorted({s["actor_id"] for s in primary}):
        for rid,rule in sorted(configured.items()):
            candidates=[s for s in primary if s["actor_id"]==actor and s["effect_id"]==rule["trigger"]]
            if not candidates:
                continue
            row=conn.execute("SELECT * FROM tycoon.milestone WHERE actor_id=%s AND rule_id=%s",(actor,rid)).fetchone()
            if rule["kind"]=="mission" and (not row or row["status"] in ("offered","declined")):
                continue
            prior=conn.execute("""SELECT count(*) AS n FROM tycoon.milestone_evidence
                WHERE actor_id=%s AND rule_id=%s AND request_id<>%s""",(actor,rid,op["request_id"])).fetchone()["n"]
            for src in candidates[:max(0,rule["count"]-prior)]:
                expected.append({"actor_id":actor,"rule_id":rid,"source_id":src["source_id"]})
    if sorted(expected,key=key)!=sorted(actual,key=key):
        raise StateError("milestone qualifying source verification failed")
    for row in rows:
        rule=configured[row["rule_id"]]
        count=conn.execute("SELECT count(*) AS n FROM tycoon.milestone_evidence WHERE actor_id=%s AND rule_id=%s",
                           (row["actor_id"],row["rule_id"])).fetchone()["n"]
        if count!=row["progress"] or count>rule["count"] or (row["status"]=="completed")!=(count==rule["count"]):
            raise StateError("milestone progress verification failed")
        if row["status"]=="completed":
            identity=uuid5(binding["campaign_id"],canonical(["milestone",row["actor_id"],row["rule_id"]]))
            applied=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",(identity,)).fetchone()
            matched={e["source_id"] for e in actual if e["actor_id"]==row["actor_id"] and e["rule_id"]==row["rule_id"]}
            matching=[s for s in primary if s["source_id"] in matched]
            if (row["reward_source"]!=identity or not applied or applied["request_id"]!=op["request_id"]
                or applied["actor_id"]!=row["actor_id"] or applied["effect_id"]!=rule["reward"]
                or not matching or applied["tick"]!=matching[-1]["tick"]):
                raise StateError("milestone reward verification failed")
            children.append({"actor_id":row["actor_id"],"effect_id":rule["reward"],"source_id":str(identity),"tick":applied["tick"]})
            completions.append((source_order[matching[-1]["source_id"]],row["actor_id"],row["rule_id"],identity,applied["tick"]))
    from .evolution import verify as verify_evolution
    children+=verify_evolution(conn,binding,op,package,[c[1:] for c in sorted(completions)],summary)
    if sorted(children,key=lambda x:x["source_id"])!=sorted(summary["children"],key=lambda x:x["source_id"]):
        raise StateError("milestone delivery verification failed")
    return children
