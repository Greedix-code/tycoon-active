"""Durable voluntary advancement offers, with configured prerequisites.

Reservation never applies the effect. Explicit acceptance rechecks eligibility.
Decline is final for this one-time rule; repeatable rules are not inferred.
"""
from dataclasses import dataclass
from uuid import uuid5

from .persistence import Context, StateError, canonical, digest
from .time_store import _payload
from .progression import definitions, exact, text, read, snapshot, transition, persist_transition


@dataclass(frozen=True)
class ReserveBreakthrough:
    context: Context
    actor_id: str
    rule_id: str
    authority_ref: str

    def payload(self):
        return _payload(self,"reserve_breakthrough",actor_id=text(self.actor_id),
                        rule_id=text(self.rule_id))


@dataclass(frozen=True)
class ResolveBreakthrough:
    context: Context
    actor_id: str
    rule_id: str
    decision: str
    authority_ref: str

    def payload(self):
        if self.decision not in ("accept","decline"):
            raise StateError("explicit breakthrough decision required")
        return _payload(self,"resolve_breakthrough",actor_id=text(self.actor_id),
                        rule_id=text(self.rule_id),decision=self.decision)


def rules(package):
    definitions(package)
    return package.configuration["progression"].get("breakthroughs",{})


def eligible(state,rule):
    t=rule.get("cultivation")
    if t and (exact(state[0][t["realm"]])!=t["index"]-1 or t["knowledge"] not in state[2]):
        return False
    f=rule.get("foundation")
    if f and (f["owned"] not in state[2] or exact(state[0][f["state"]])!=exact(f["from"])):
        return False
    return all(exact(state[0][k])>=exact(v) for k,v in rule["requires"].items())


def cultivation_boundaries(package,state,refinement):
    """Only registered, learned paths affect the actor's actual practice."""
    from .advancement_rate import realm_terms
    values,_,grants=state
    for rule in rules(package).values():
        t=rule.get("cultivation")
        if not t or t["refinement"]!=refinement or t["knowledge"] not in grants:
            continue
        index=t["index"]
        threshold,_,_=realm_terms(index)
        current=exact(values[t["realm"]])
        if current==index-1:
            yield threshold
        elif current==index:
            yield 2*threshold
            yield 4*threshold


def cultivation_minor_changes(package,state,refinement):
    from .advancement_rate import realm_terms
    values,_,grants=state
    for rule in rules(package).values():
        t=rule.get("cultivation")
        if not t or t["refinement"]!=refinement or t["knowledge"] not in grants:
            continue
        index=t["index"]
        if exact(values[t["realm"]])!=index:
            continue
        threshold,bonus,_=realm_terms(index)
        first=3*(index-1)+1
        stage=exact(values[t["stage"]])
        changes=[]
        for offset,multiple in ((1,2),(2,4)):
            if stage<first+offset and exact(values[refinement])>=multiple*threshold:
                changes.extend(dict(definition=k,action="delta",amount=str(exact(bonus)/5))
                               for k in ("STR","AGI","END"))
                changes.append(dict(definition=t["stage"],action="floor",amount=str(first+offset)))
        return changes
    return []


def view(conn,binding,package,actor_id):
    state=read(conn,package,actor_id,binding["tick"])
    existing={r["rule_id"]:r["status"] for r in conn.execute(
        "SELECT rule_id,status FROM tycoon.breakthrough WHERE actor_id=%s",(actor_id,)).fetchall()}
    return [{"rule_id":key,"status":existing.get(key,"eligible"),
             "eligible":eligible(state,rule)}
            for key,rule in sorted(rules(package).items())
            if key in existing or eligible(state,rule)]


def plan(conn,binding,request,package):
    rule=rules(package).get(request.rule_id)
    if not rule:
        raise StateError("unknown breakthrough")
    tick=binding["tick"]
    actor=request.actor_id
    source=uuid5(binding["campaign_id"],canonical(["breakthrough",actor,request.rule_id]))
    existing=conn.execute("SELECT * FROM tycoon.breakthrough WHERE actor_id=%s AND rule_id=%s",
                          (actor,request.rule_id)).fetchone()
    before=read(conn,package,actor,tick)
    after=before
    changes=[]
    if isinstance(request,ReserveBreakthrough):
        if existing:
            raise StateError("breakthrough already reserved or resolved")
        if not eligible(before,rule):
            raise StateError("breakthrough prerequisites not met")
        status="offered"
    else:
        reconsider=bool((rule.get("cultivation") or rule.get("foundation")) and request.decision=="accept" and existing and existing["status"]=="declined")
        if not existing or (existing["status"]!="offered" and not reconsider) or existing["source_id"]!=source:
            raise StateError("no unresolved breakthrough")
        status="accepted" if request.decision=="accept" else "declined"
        if status=="accepted":
            if not eligible(before,rule):
                raise StateError("breakthrough prerequisites no longer met")
            after,changes=transition(package,before,rule["effect"],source,tick,reserved=True)
    details={"kind":"breakthrough","actor_id":actor,"rule_id":request.rule_id,
             "source_id":str(source),"status":status,"rank_changes":changes,
             "state_digest":digest(canonical(snapshot(package,after,tick)))}
    from .host_earned import EarnedPlan
    earned=EarnedPlan(conn,binding,request.context.request_id,package,None)
    t=rule.get("cultivation")
    if status=="accepted" and t:
        earned.cultivation(actor,source,tick,[(t["realm"],"major",t["index"])])
    recognition,settle=earned.result(0)
    if recognition is not None:
        details["host_earned"]=recognition
    def apply():
        if status=="offered":
            conn.execute("""INSERT INTO tycoon.breakthrough
                (actor_id,rule_id,source_id,offered_request,offered_tick,status)
                VALUES (%s,%s,%s,%s,%s,'offered')""",
                (actor,request.rule_id,source,request.context.request_id,tick))
        else:
            if status=="accepted":
                persist_transition(conn,request.context.request_id,actor,rule["effect"],source,tick,before,after)
            if conn.execute("""UPDATE tycoon.breakthrough SET status=%s,resolved_request=%s
                WHERE actor_id=%s AND rule_id=%s AND status=%s""",
                (status,request.context.request_id,actor,request.rule_id,existing["status"])).rowcount!=1:
                raise StateError("breakthrough resolution conflict")
        if settle is not None:
            settle()
    return tick,True,details,apply


def verify(conn,binding,op,data,package):
    r=op["receipt"]
    actor,rule_id=data["actor_id"],data["rule_id"]
    rule=rules(package)[rule_id]
    source=uuid5(binding["campaign_id"],canonical(["breakthrough",actor,rule_id]))
    row=conn.execute("SELECT * FROM tycoon.breakthrough WHERE actor_id=%s AND rule_id=%s",
                     (actor,rule_id)).fetchone()
    status=("offered" if data["kind"]=="reserve_breakthrough" else
            "accepted" if data["decision"]=="accept" else "declined")
    if (not row or row["source_id"]!=source or row["status"]!=status
        or r["source_id"]!=str(source) or r["status"]!=status
        or r["actor_id"]!=actor or r["rule_id"]!=rule_id
        or (status=="offered" and (row["offered_request"]!=op["request_id"]
            or row["offered_tick"]!=binding["tick"]))
        or (status!="offered" and row["resolved_request"]!=op["request_id"])):
        raise StateError("breakthrough verification failed")
    application=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",
                             (source,)).fetchone()
    if status=="accepted":
        if (not application or application["actor_id"]!=actor or application["effect_id"]!=rule["effect"]
            or application["request_id"]!=op["request_id"] or application["tick"]!=binding["tick"]):
            raise StateError("breakthrough effect verification failed")
    elif application:
        raise StateError("unaccepted breakthrough applied")
    state=read(conn,package,actor,binding["tick"])
    if digest(canonical(snapshot(package,state,binding["tick"])))!=r["state_digest"]:
        raise StateError("breakthrough state verification failed")
    from .host_earned import verify as verify_earned
    t=rule.get("cultivation")
    major=(actor,source,t["realm"],t["index"]) if status=="accepted" and t else None
    verify_earned(conn,binding,op,package,0,major=major)
