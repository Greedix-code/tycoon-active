"""Configured character effects. No universal stats, levels or combat formula."""
from dataclasses import dataclass
from fractions import Fraction
from uuid import UUID

from .persistence import Context, StateError, canonical, digest
from .time_store import _payload


def exact(value):
    if type(value) is not int and not isinstance(value,(str,Fraction)):
        raise StateError("exact progression value required")
    try:
        return Fraction(value)
    except (ValueError,ZeroDivisionError) as exc:
        raise StateError("invalid progression value") from exc


def text(value):
    if not isinstance(value,str) or not value.strip():
        raise StateError("invalid progression identity")
    return value


NUMERIC={"attribute","skill","resource","condition"}
GRANTS={"knowledge","ability"}


def definitions(package):
    package.require("progression")
    cfg=package.configuration["progression"]
    defs=cfg.get("definitions",{})
    effects=cfg.get("effects",{})
    if not defs:
        raise StateError("progression definitions required")
    for key,d in defs.items():
        text(key)
        kind=d.get("kind")
        if kind not in NUMERIC|GRANTS:
            raise StateError("unknown progression definition kind")
        if kind in NUMERIC:
            check_value(d,exact(d["initial"]))
            last=None
            labels=set()
            for rank in d.get("ranks",()):
                threshold=exact(rank["at"])
                label=text(rank["id"])
                if (last is not None and threshold<=last) or label in labels:
                    raise StateError("unordered or duplicate rank")
                last=threshold
                labels.add(label)
    for key,changes in effects.items():
        text(key)
        if not changes:
            raise StateError("empty effect")
        validate_changes(defs,changes)
    for key,rule in cfg.get("breakthroughs",{}).items():
        text(key)
        if rule["effect"] not in effects or not rule.get("requires"):
            raise StateError("invalid breakthrough rule")
        for k,minimum in rule["requires"].items():
            if k not in defs or defs[k]["kind"] not in NUMERIC:
                raise StateError("invalid breakthrough requirement")
            exact(minimum)
    return defs,effects


def validate_changes(defs,changes):
    """Shared typed domain effect validation; no arbitrary state replacement."""
    from collections.abc import Mapping
    if not isinstance(changes,(list,tuple)) or not changes:
        raise StateError("empty or invalid effect")
    for change in changes:
        if not isinstance(change,Mapping) or not {"definition","action"}<=set(change):
            raise StateError("invalid effect change")
        d=defs.get(text(change["definition"]))
        action=change["action"]
        if not d:
            raise StateError("unknown effect definition")
        fields={"definition","action"}
        if action in ("delta","floor") and d["kind"] in NUMERIC and set(change)==fields|{"amount"}:
            exact(change["amount"])
        elif action=="modifier" and d["kind"] in {"attribute","skill"} and set(change)==fields|{"amount","slot","duration"}:
            exact(change["amount"])
            text(change["slot"])
            if type(change["duration"]) is not int or change["duration"]<=0:
                raise StateError("invalid modifier duration")
        elif action=="grant" and d["kind"] in GRANTS and set(change)==fields:
            pass
        else:
            raise StateError("unsupported configured effect")


def check_value(d,value):
    if ("min" in d and value<exact(d["min"])) or ("max" in d and value>exact(d["max"])):
        raise StateError("progression value outside configured range")


def rank_at(d,value):
    result=None
    for rank in d.get("ranks",()):
        if value>=exact(rank["at"]):
            result=rank["id"]
    return result


@dataclass(frozen=True)
class ApplyEffect:
    context: Context
    actor_id: str
    effect_id: str
    source_id: UUID
    authority_ref: str

    def payload(self):
        if not isinstance(self.source_id,UUID):
            raise StateError("invalid progression source")
        return _payload(self,"progression_effect",actor_id=text(self.actor_id),
                        effect_id=text(self.effect_id),source_id=str(self.source_id))


def initial_values(package,actor_id):
    """Resolve pinned per-actor overrides; validate before any initialization write."""
    from collections.abc import Mapping
    defs,_=definitions(package)
    text(actor_id)
    profiles=package.configuration["progression"].get("initial_values",{})
    if not isinstance(profiles,Mapping):
        raise StateError("invalid initial character profiles")
    overrides=profiles.get(actor_id,{})
    numeric={k:d for k,d in defs.items() if d["kind"] in NUMERIC}
    if not isinstance(overrides,Mapping) or set(overrides)-set(numeric):
        raise StateError("invalid initial character values")
    values={}
    for key,definition in numeric.items():
        value=exact(overrides.get(key,definition["initial"]))
        check_value(definition,value)
        values[key]=str(value)
    return values


def initialize_character(conn,package,actor_id,name):
    """Administrative initialization only; no arbitrary runtime stat edits."""
    values=initial_values(package,actor_id)
    conn.execute("INSERT INTO tycoon.character VALUES (%s,%s)",(text(actor_id),text(name)))
    with conn.cursor() as cur:
        cur.executemany("INSERT INTO tycoon.character_value VALUES (%s,%s,%s)",
            [(actor_id,key,value) for key,value in values.items()])


def read(conn,package,actor_id,tick):
    defs,_=definitions(package)
    actor=conn.execute("SELECT * FROM tycoon.character WHERE id=%s",(actor_id,)).fetchone()
    if not actor:
        raise StateError("unknown character")
    values={r["definition_id"]:str(exact(r["value"])) for r in conn.execute(
        "SELECT definition_id,value FROM tycoon.character_value WHERE actor_id=%s",(actor_id,)).fetchall()}
    if set(values)!={k for k,d in defs.items() if d["kind"] in NUMERIC}:
        raise StateError("character definitions mismatch")
    modifiers={}
    for r in conn.execute("""SELECT definition_id,slot,amount,expires_tick,source_id
        FROM tycoon.character_modifier WHERE actor_id=%s ORDER BY definition_id,slot""",(actor_id,)).fetchall():
        modifiers[(r["definition_id"],r["slot"])]={
            **r,"amount":str(exact(r["amount"])),"source_id":str(r["source_id"])}
    grants={r["definition_id"]:str(r["source_id"]) for r in conn.execute(
        "SELECT definition_id,source_id FROM tycoon.character_grant WHERE actor_id=%s",(actor_id,)).fetchall()}
    return values,modifiers,grants


def snapshot(package,state,tick):
    defs,_=definitions(package)
    values,modifiers,grants=state
    effective={}
    ranks={}
    for k,v in values.items():
        base=exact(v)
        check_value(defs[k],base)
        total=base+sum((exact(m["amount"]) for (definition,_),m in modifiers.items()
                       if definition==k and m["expires_tick"]>tick),Fraction())
        effective[k]=str(total)
        rank=rank_at(defs[k],base)
        if rank is not None:
            ranks[k]=rank
    return {"base":values,"effective":effective,"ranks":ranks,
            "modifiers":[m for _,m in sorted(modifiers.items())],
            "knowledge":sorted(k for k in grants if defs[k]["kind"]=="knowledge"),
            "abilities":sorted(k for k in grants if defs[k]["kind"]=="ability"),
            "grant_sources":grants}


def transition(package,before,effect_id,source_id,tick,*,reserved=False):
    defs,effects=definitions(package)
    if effect_id not in effects:
        raise StateError("unknown configured effect")
    if not reserved and effect_id in {r["effect"] for r in
            package.configuration["progression"].get("breakthroughs",{}).values()}:
        raise StateError("breakthrough requires reserved consent")
    return apply_changes(package,before,effects[effect_id],source_id,tick)


def apply_changes(package,before,changes,source_id,tick):
    """One transition for configured effects and actual specified rewards."""
    defs,_=definitions(package)
    validate_changes(defs,changes)
    values,modifiers,grants=(d.copy() for d in before)
    for change in changes:
        k=change["definition"]
        action=change["action"]
        if action in ("delta","floor"):
            value=(exact(values[k])+exact(change["amount"]) if action=="delta"
                   else max(exact(values[k]),exact(change["amount"])))
            check_value(defs[k],value)
            values[k]=str(value)
        elif action=="modifier":
            expiry=tick+change["duration"]
            if expiry>2**63-1:
                raise StateError("modifier expiry outside tick range")
            modifiers[(k,change["slot"])]=dict(definition_id=k,slot=change["slot"],
                amount=str(exact(change["amount"])),expires_tick=expiry,source_id=str(source_id))
        else:
            if k in grants:
                raise StateError("capability already granted")
            grants[k]=str(source_id)
    after=(values,modifiers,grants)
    result=snapshot(package,after,tick)
    old=snapshot(package,before,tick)
    changes=[{"definition":k,"before":old["ranks"].get(k),"after":result["ranks"].get(k)}
             for k in sorted(set(old["ranks"])|set(result["ranks"]))
             if old["ranks"].get(k)!=result["ranks"].get(k)]
    return after,changes


def persist_transition(conn,request_id,actor_id,effect_id,source_id,tick,before,after):
    values,modifiers,grants=after
    conn.execute("INSERT INTO tycoon.progression_application VALUES (%s,%s,%s,%s,%s)",
        (source_id,request_id,actor_id,effect_id,tick))
    for k,v in values.items():
        if v!=before[0][k]:
            conn.execute("UPDATE tycoon.character_value SET value=%s WHERE actor_id=%s AND definition_id=%s",
                         (v,actor_id,k))
    for key,m in modifiers.items():
        if m!=before[1].get(key):
            conn.execute("""INSERT INTO tycoon.character_modifier
                (actor_id,definition_id,slot,amount,expires_tick,source_id) VALUES (%s,%s,%s,%s,%s,%s)
                ON CONFLICT(actor_id,definition_id,slot) DO UPDATE SET amount=excluded.amount,
                    expires_tick=excluded.expires_tick,source_id=excluded.source_id""",
                (actor_id,*key,m["amount"],m["expires_tick"],source_id))
    for k in grants.keys()-before[2].keys():
        conn.execute("INSERT INTO tycoon.character_grant VALUES (%s,%s,%s)",
                     (actor_id,k,source_id))


def plan(conn,binding,request,package):
    if conn.execute("SELECT 1 FROM tycoon.progression_application WHERE source_id=%s",
                    (request.source_id,)).fetchone():
        raise StateError("progression source already applied")
    tick=binding["tick"]
    before=read(conn,package,request.actor_id,tick)
    after,changes=transition(package,before,request.effect_id,request.source_id,tick)
    details={"kind":"progression","actor_id":request.actor_id,"effect_id":request.effect_id,
             "source_id":str(request.source_id),"rank_changes":changes,
             "state_digest":digest(canonical(snapshot(package,after,tick)))}
    from .rewards import plan_selection
    rewards,reward_apply,final_state,reward_ranks=plan_selection(conn,binding,request,package,after)
    if rewards:
        details["rewards"]=rewards
        details["rank_changes"]+=reward_ranks
        details["state_digest"]=digest(canonical(snapshot(package,final_state,tick)))
    from .milestones import MilestonePlan
    milestones=MilestonePlan(conn,binding,request.context.request_id,package)
    final_state,writes=milestones.source(request.actor_id,request.effect_id,request.source_id,tick,final_state)
    if milestones.changed:
        details["milestone_progress"]=milestones.summary()
        for *_,ranks in writes:
            details["rank_changes"]+=ranks
        details["state_digest"]=digest(canonical(snapshot(package,final_state,tick)))
    def apply():
        persist_transition(conn,request.context.request_id,request.actor_id,request.effect_id,
                           request.source_id,tick,before,after)
        reward_apply()
        for actor,effect,source,at,old,new,_ in writes:
            persist_transition(conn,request.context.request_id,actor,effect,source,at,old,new)
        milestones.apply()
    return tick,True,details,apply


def verify_effect(conn,binding,op,data,package):
    r=op["receipt"]
    application=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",
                             (UUID(data["source_id"]),)).fetchone()
    if (not application or application["request_id"]!=op["request_id"]
        or application["actor_id"]!=data["actor_id"] or application["effect_id"]!=data["effect_id"]
        or application["tick"]!=binding["tick"]
        or any(r[k]!=data[k] for k in ("source_id","actor_id","effect_id"))):
        raise StateError("independent progression verification failed")
    result=view(conn,binding,package,data["actor_id"])
    if digest(canonical(result))!=r["state_digest"]:
        raise StateError("independent progression verification failed")


def view(conn,binding,package,actor_id):
    return snapshot(package,read(conn,package,actor_id,binding["tick"]),binding["tick"])
