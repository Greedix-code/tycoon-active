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
    # Newly registered skills have an implicit zero until acquired. Existing
    # pinned numeric rows must still be present.
    for key in package.configuration["progression"].get("runtime_definition_ids",()):
        if defs[key]["kind"] in ("skill","resource"):
            values.setdefault(key,"0")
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
            conn.execute("""INSERT INTO tycoon.character_value(actor_id,definition_id,value)
                VALUES (%s,%s,%s) ON CONFLICT(actor_id,definition_id) DO UPDATE SET value=excluded.value""",
                         (actor_id,k,v))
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


# Runtime definitions are immutable, verified operation records. The installed
# package digest remains the identity of the baseline, not of evolving state.
def runtime_package(conn,package):
    if "progression" not in package.capabilities:
        return package
    import json
    from dataclasses import replace
    from .modules import _freeze
    cfg=package.configuration["progression"]
    defs=dict(cfg["definitions"])
    effects=dict(cfg.get("effects",{}))
    added=[]
    breakthroughs=dict(cfg.get("breakthroughs",{}))
    methods=dict(cfg.get("methods",{}))
    templates=dict(package.configuration["time"].get("activity_templates",{})) if "time" in package.capabilities else {}
    rows=conn.execute("""SELECT payload,receipt FROM tycoon.operation
        WHERE verified AND receipt->>'kind'='runtime_definition'
        ORDER BY result_revision,request_id""").fetchall()
    for row in rows:
        data=json.loads(row["payload"])
        key,d=definition_terms(data)
        if d["kind"]=="foundation_transition":
            if data["kind"]!="register_definition" or row["receipt"]["definition"]!={"id":key,**d}:
                raise StateError("runtime foundation transition journal mismatch")
            rule,changes=foundation_rule(key,d,defs,effects,breakthroughs)
            breakthroughs[key]=_freeze(rule)
            effects[key]=_freeze(changes)
            continue
        if d["kind"]=="cultivation_realm":
            if data["kind"]!="register_definition" or row["receipt"]["definition"]!={"id":key,**d}:
                raise StateError("runtime cultivation realm journal mismatch")
            rule,changes=cultivation_realm_rule(key,d,defs,effects,breakthroughs)
            breakthroughs[key]=_freeze(rule)
            effects[key]=_freeze(changes)
            continue
        if d["kind"]=="cultivation_method":
            if data["kind"]!="register_definition" or row["receipt"]["definition"]!={"id":key,**d}:
                raise StateError("runtime cultivation method journal mismatch")
            validate_cultivation_method(key,d,defs,methods,templates)
            methods[key]=_freeze(d["continuous"])
            templates[key]=_freeze(cultivation_template(key))
            continue
        if d["kind"]=="method":
            if key in effects or data["kind"]!="register_definition" or row["receipt"]["definition"]!={"id":key,**d}:
                raise StateError("runtime method journal mismatch")
            validate_changes(defs,d["changes"])
            effects[key]=_freeze(d["changes"])
            continue
        if key in defs or data["kind"]!="register_definition" or row["receipt"]["definition"]!={"id":key,**d}:
            raise StateError("runtime definition journal mismatch")
        defs[key]=_freeze(d)
        added.append(key)
    if not rows:
        return package
    configuration={**package.configuration,"progression":{
        **cfg,"definitions":defs,"effects":effects,"methods":methods,"breakthroughs":breakthroughs,"runtime_definition_ids":tuple(added)}}
    if "time" in package.capabilities:
        configuration["time"]={**package.configuration["time"],"activity_templates":templates}
    return replace(package,configuration=configuration)


def definition_terms(data):
    key=text(data["definition_id"])
    name=text(data["name"])
    description=text(data["description"])
    kind=data["definition_kind"]
    ranks=data["ranks"]
    if len(key)>200 or len(name)>200 or len(description)>4000 or kind not in {"skill","knowledge","ability","method","resource","cultivation_method","cultivation_realm","foundation_transition"}:
        raise StateError("invalid runtime definition")
    if not isinstance(ranks,list) or len(ranks)>30 or (kind!="skill" and ranks):
        raise StateError("invalid runtime ranks")
    d={"kind":kind,"name":name,"description":description}
    if kind in ("method","foundation_transition"):
        changes=data.get("changes")
        if not isinstance(changes,list) or not changes or len(changes)>100:
            raise StateError("invalid advancement method effects")
        d["changes"]=changes
    elif data.get("changes"):
        raise StateError("effects require advancement method")
    if kind=="foundation_transition":
        f=data.get("foundation")
        if (not isinstance(f,dict) or set(f)!={"owned","state","from","to","requires"}
            or not isinstance(f["requires"],dict) or not f["requires"]):
            raise StateError("invalid foundation transformation terms")
        old,new=exact(f["from"]),exact(f["to"])
        if old<0 or new<=old or old.denominator!=1 or new.denominator!=1:
            raise StateError("invalid foundation state transition")
        d["foundation"]={"owned":text(f["owned"]),"state":text(f["state"]),"from":str(old),"to":str(new),
                         "requires":{text(k):str(exact(v)) for k,v in f["requires"].items()}}
    elif data.get("foundation") is not None:
        raise StateError("foundation terms require foundation transition")
    if kind=="resource":
        d.update(initial="0",min="0")
    if kind=="cultivation_method" and isinstance(data.get("continuous"),dict) and "recovery_capacity" in data["continuous"]:
        c=data["continuous"]
        if (set(c)!={"knowledge","rates","recovery_capacity"} or not isinstance(c["rates"],dict)
            or len(c["rates"])!=1):
            raise StateError("invalid reserve recovery terms")
        key_rate,rate=next(iter(c["rates"].items()))
        if exact(rate)<=0 or key_rate==c["recovery_capacity"]:
            raise StateError("invalid reserve recovery rate or capacity")
        d["continuous"]={"knowledge":text(c["knowledge"]),"rates":{text(key_rate):str(exact(rate))},
                         "recovery_capacity":text(c["recovery_capacity"])}
    elif kind=="cultivation_method":
        c=data.get("continuous")
        if (not isinstance(c,dict) or not {"knowledge","rates","rate_policy","system_guided"}<=set(c)
            or set(c)-{"knowledge","rates","rate_policy","system_guided","resource_yield"}):
            raise StateError("invalid cultivation method terms")
        p=c["rate_policy"]
        if (not isinstance(p,dict) or set(p)!={"kind","definition","outputs"} or p["kind"]!="cultivation"
            or not isinstance(p["outputs"],list) or len(p["outputs"])!=1 or type(c["system_guided"]) is not bool
            or not isinstance(c["rates"],dict) or not c["rates"]):
            raise StateError("invalid cultivation rate policy")
        output=text(p["outputs"][0])
        rates={text(k):str(exact(v)) for k,v in c["rates"].items()}
        if output not in rates or exact(rates[output])<=0 or any(exact(v)>=0 for k,v in rates.items() if k!=output):
            raise StateError("cultivation method requires one positive output and separate input costs")
        d["continuous"]={"knowledge":text(c["knowledge"]),"rates":rates,
                         "rate_policy":{"kind":"cultivation","definition":text(p["definition"]),"outputs":[output]},
                         "system_guided":c["system_guided"]}
        if "resource_yield" in c:
            y=exact(c["resource_yield"])
            if y<=0:
                raise StateError("positive resource conversion yield required")
            d["continuous"]["resource_yield"]=str(y)
    elif data.get("continuous") is not None:
        raise StateError("continuous terms require cultivation method")
    if kind=="cultivation_realm":
        terms=data.get("realm")
        required={"index","refinement","realm","stage","reserve","capacity","coefficient","knowledge"}
        if not isinstance(terms,dict) or not required<=set(terms) or set(terms)-required-{"law"}:
            raise StateError("invalid cultivation realm terms")
        index=terms["index"]
        from .advancement_rate import realm_terms
        realm_terms(index)
        c=exact(terms["coefficient"])
        if c<=0 or (index>=5 and not terms.get("law")):
            raise StateError("invalid capacity or missing law prerequisite")
        d["realm"]={k:text(terms[k]) for k in required-{"index","coefficient"}}
        d["realm"].update(index=index,coefficient=str(c))
        if terms.get("law"):
            d["realm"]["law"]=text(terms["law"])
    elif data.get("realm") is not None:
        raise StateError("realm terms require cultivation realm")
    if kind=="skill":
        d.update(initial="0",min="0",ranks=[])
        previous=Fraction()
        seen=set()
        for rank in ranks:
            if not isinstance(rank,dict) or set(rank)!={"id","at"}:
                raise StateError("invalid runtime rank")
            label=text(rank["id"])
            n=exact(rank["at"])
            if len(label)>200 or n<=previous or label in seen:
                raise StateError("unordered or duplicate runtime rank")
            d["ranks"].append({"id":label,"at":str(n)})
            previous=n
            seen.add(label)
    return key,d


@dataclass(frozen=True)
class RegisterDefinition:
    context: Context
    definition_id: str
    definition_kind: str
    name: str
    description: str
    ranks: list
    authority_ref: str

    changes: list | None = None
    continuous: dict | None = None
    realm: dict | None = None
    foundation: dict | None = None

    def payload(self):
        fields=dict(definition_id=self.definition_id,definition_kind=self.definition_kind,
                    name=self.name,description=self.description,ranks=self.ranks)
        if self.changes is not None:
            fields["changes"]=self.changes
        if self.continuous is not None:
            fields["continuous"]=self.continuous
        if self.realm is not None:
            fields["realm"]=self.realm
        if self.foundation is not None:
            fields["foundation"]=self.foundation
        definition_terms(fields)
        return _payload(self,"register_definition",**fields)


def cultivation_template(key):
    return {"max_duration":2**63-1,"rate":"1","exclusive":True,"method":key}


def validate_cultivation_method(key,d,defs,methods,templates):
    c=d["continuous"]
    if key in methods or key in templates:
        raise StateError("cultivation method already registered")
    if (defs.get(c["knowledge"],{}).get("kind")!="knowledge"
        or any(defs.get(k,{}).get("kind")!="resource" for k in c["rates"])):
        raise StateError("cultivation method requires registered knowledge and resources")
    if "recovery_capacity" in c:
        if defs.get(c["recovery_capacity"],{}).get("kind")!="resource":
            raise StateError("reserve recovery requires registered capacity")
    elif defs.get(c["rate_policy"]["definition"],{}).get("kind")!="attribute":
        raise StateError("cultivation method requires registered aptitude")


def cultivation_realm_rule(key,d,defs,effects,rules):
    from .advancement_rate import realm_terms
    t=d["realm"]
    index=t["index"]
    threshold,bonus,capacity=realm_terms(index)
    resources=[t[k] for k in ("refinement","realm","stage","reserve","capacity")]
    if (key in effects or key in rules or len(set(resources))!=5
        or any(defs.get(k,{}).get("kind")!="resource" for k in resources)
        or defs.get(t["knowledge"],{}).get("kind")!="knowledge"
        or ("law" in t and defs.get(t["law"],{}).get("kind")!="skill")):
        raise StateError("invalid or duplicate cultivation realm binding")
    for rule in rules.values():
        other=rule.get("cultivation")
        if other and other["realm"]==t["realm"]:
            if other["index"]==index:
                raise StateError("cultivation realm already registered")
            if any(other[k]!=t[k] for k in ("refinement","stage","reserve","capacity")):
                raise StateError("cultivation path binding changed")
    requires={t["refinement"]:str(threshold)}
    if index>=5:
        requires[t["law"]]=str(100*5**(index-5))
    rule={"effect":key,"requires":requires,"cultivation":t}
    cap=exact(t["coefficient"])*capacity
    changes=[dict(definition=k,action="delta",amount=str(bonus))
             for k in ("STR","AGI","END","INT","PER","WILL")]
    changes.extend(dict(definition=k,action="floor",amount=str(v)) for k,v in
                   ((t["realm"],index),(t["stage"],3*(index-1)+1),(t["capacity"],cap)))
    if index==1:
        changes.append(dict(definition=t["reserve"],action="floor",amount=str(cap)))
    validate_changes(defs,changes)
    return rule,changes


def foundation_rule(key,d,defs,effects,rules):
    f=d["foundation"]
    if (key in effects or key in rules or defs.get(f["owned"],{}).get("kind") not in GRANTS
        or defs.get(f["state"],{}).get("kind")!="resource"
        or any(defs.get(k,{}).get("kind") not in NUMERIC or exact(v)<0 for k,v in f["requires"].items())):
        raise StateError("invalid foundation prerequisites")
    changes=d["changes"]
    validate_changes(defs,changes)
    if any(c["definition"]==f["state"] for c in changes):
        raise StateError("foundation state changes through consent transition only")
    for c in changes:
        if c["action"]=="delta" and defs[c["definition"]]["kind"]=="resource" and exact(c["amount"])<0:
            if exact(f["requires"].get(c["definition"],"0")) < -exact(c["amount"]):
                raise StateError("foundation cost exceeds prerequisite")
    rule={"effect":key,"requires":f["requires"],"foundation":f}
    return rule,[*changes,dict(definition=f["state"],action="floor",amount=f["to"])]


def definition_record(package,data):
    key,d=definition_terms(data)
    defs,effects=definitions(package)
    if d["kind"]=="foundation_transition":
        foundation_rule(key,d,defs,effects,package.configuration["progression"].get("breakthroughs",{}))
    elif d["kind"]=="cultivation_realm":
        cultivation_realm_rule(key,d,defs,effects,package.configuration["progression"].get("breakthroughs",{}))
    elif d["kind"]=="cultivation_method":
        package.require("time")
        validate_cultivation_method(key,d,defs,package.configuration["progression"].get("methods",{}),
                                    package.configuration["time"].get("activity_templates",{}))
    elif d["kind"]=="method":
        if key in effects:
            raise StateError("method already registered")
        validate_changes(defs,d["changes"])
    elif key in defs:
        raise StateError("definition already registered")
    return {"id":key,**d}


def plan_definition(conn,binding,request,package):
    import json
    row=definition_record(package,json.loads(request.payload()))
    return binding["tick"],True,{"kind":"runtime_definition","definition":row},lambda:None


def verify_definition(conn,binding,op,data,package):
    row=definition_record(package,data)
    if op["receipt"].get("definition")!=row or op["receipt"].get("kind")!="runtime_definition":
        raise StateError("runtime definition verification failed")
    if conn.execute("SELECT 1 FROM tycoon.progression_application WHERE request_id=%s",(op["request_id"],)).fetchone():
        raise StateError("registration cannot apply a character effect")


@dataclass(frozen=True)
class RegisterCharacter:
    context: Context
    actor_id: str
    name: str
    values: dict
    authority_ref: str

    def payload(self):
        if not isinstance(self.values,dict) or len(self.values)>100:
            raise StateError("invalid initial character values")
        return _payload(self,"register_character",actor_id=text(self.actor_id),name=text(self.name),
                        values={text(k):str(exact(v)) for k,v in self.values.items()})


def character_terms(package,data):
    actor=text(data["actor_id"])
    name=text(data["name"])
    if len(actor)>200 or len(name)>200:
        raise StateError("invalid character identity")
    values=initial_values(package,actor)
    defs,_=definitions(package)
    for key,value in data["values"].items():
        if key not in values:
            raise StateError("unknown initial numeric definition")
        check_value(defs[key],exact(value))
        values[key]=str(exact(value))
    return dict(id=actor,name=name,values=values)


def plan_character(conn,binding,request,package):
    import json
    row=character_terms(package,json.loads(request.payload()))
    if conn.execute("SELECT 1 FROM tycoon.character WHERE id=%s",(row["id"],)).fetchone():
        raise StateError("character already registered")
    def apply():
        conn.execute("INSERT INTO tycoon.character VALUES (%s,%s)",(row["id"],row["name"]))
        with conn.cursor() as cur:
            cur.executemany("INSERT INTO tycoon.character_value VALUES (%s,%s,%s)",
                [(row["id"],k,v) for k,v in row["values"].items()])
    return binding["tick"],True,{"kind":"runtime_character","character":row},apply


def verify_character(conn,binding,op,data,package):
    row=character_terms(package,data)
    actor=conn.execute("SELECT * FROM tycoon.character WHERE id=%s",(row["id"],)).fetchone()
    values,modifiers,grants=read(conn,package,row["id"],binding["tick"])
    if (actor!={"id":row["id"],"name":row["name"]} or values!=row["values"] or modifiers or grants
        or op["receipt"].get("character")!=row):
        raise StateError("runtime character verification failed")
