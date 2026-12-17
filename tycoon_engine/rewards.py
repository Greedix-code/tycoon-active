"""Initial configured reward triggers from actual progression applications.

Selection creates an entitlement, not a fabricated delivered benefit.
Pending activation routes through the authoritative progression domain.
Creative specifications are constrained to campaign-approved mechanical effects.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5
from psycopg.types.json import Jsonb

from .persistence import Context, StateError, canonical, digest
from .progression import definitions, read, snapshot, transition, persist_transition, text
from .rng import RandomPlan, validate_choices, verify_draws
from .time_store import _payload


def matching(package,effect):
    if "system" not in package.capabilities:
        return []
    rules=package.configuration["system"].get("progression_rewards",{})
    if not rules:
        return []
    _,effects=definitions(package)
    reserved={r["effect"] for r in package.configuration["progression"].get("breakthroughs",{}).values()}
    matches=[]
    for rule_id,rule in sorted(rules.items()):
        text(rule_id)
        if rule["effect"] not in effects:
            raise StateError("unknown reward trigger effect")
        options=rule["outcomes"]
        choices=[[key,item["weight"]] for key,item in sorted(options.items())]
        validate_choices(choices)
        for item in options.values():
            if item["kind"]=="effect":
                if item["effect"] not in effects or item["effect"] in reserved:
                    raise StateError("invalid reward effect")
                if item.get("delivery","consent") not in ("consent","automatic"):
                    raise StateError("invalid reward delivery policy")
            elif item["kind"]=="creative":
                allowed=item.get("allowed_effects",())
                if (not allowed or len(set(allowed))!=len(allowed)
                    or any(e not in effects or e in reserved for e in allowed)):
                    raise StateError("invalid creative reward constraints")
            else:
                raise StateError("unsupported reward outcome")
        if rule["effect"]==effect:
            matches.append((rule_id,options,choices))
    return matches


def reward_id(binding,rule_id,source):
    return uuid5(binding["campaign_id"],canonical(["progression_reward",rule_id,str(source)]))


def public(row):
    return {"reward_id":str(row["id"]),"outcome_id":row["outcome_id"],
            "status":row["status"],"effect_id":row["effect_id"],
            "specification":row["specification"],"constraints":row["constraints"]}


def plan_selection(conn,binding,request,package,state):
    matches=matching(package,request.effect_id)
    if not matches:
        return [],lambda:None,state,[]
    rng=RandomPlan(conn,binding["campaign_id"],request.context.request_id)
    rows=[]
    writes=[]
    ranks=[]
    for rule_id,options,choices in matches:
        identity=reward_id(binding,rule_id,request.source_id)
        selected=rng.draw(identity,"system.rewards",rule_id,choices)
        item=options[selected]
        effect=item["effect"] if item["kind"]=="effect" else None
        automatic=effect is not None and item.get("delivery","consent")=="automatic"
        constraints={"allowed_effects":list(item["allowed_effects"])} if effect is None else None
        if automatic:
            after,changes=transition(package,state,effect,identity,binding["tick"])
            writes.append((request.context.request_id,request.actor_id,effect,identity,binding["tick"],state,after))
            state=after
            ranks.extend(changes)
        rows.append(dict(id=identity,rule_id=rule_id,source_id=request.source_id,
            actor_id=request.actor_id,selected_request=request.context.request_id,
            selected_tick=binding["tick"],outcome_id=selected,effect_id=effect,
            constraints=constraints,specification=None,
            status="delivered" if automatic else "pending_activation" if effect else "pending_specification",
            delivered_request=request.context.request_id if automatic else None))
    def apply():
        rng.apply()
        for args in writes:
            persist_transition(conn,*args)
        with conn.cursor() as cur:
            cur.executemany("""INSERT INTO tycoon.reward
                (id,rule_id,source_id,actor_id,selected_request,selected_tick,outcome_id,effect_id,
                 constraints,specification,status,delivered_request)
                VALUES (%(id)s,%(rule_id)s,%(source_id)s,%(actor_id)s,%(selected_request)s,
                 %(selected_tick)s,%(outcome_id)s,%(effect_id)s,%(constraints)s,%(specification)s,%(status)s,%(delivered_request)s)""",
                [{**r,"constraints":Jsonb(r["constraints"]) if r["constraints"] is not None else None} for r in rows])
    return [public(r) for r in rows],apply,state,ranks


def verify_selection(conn,binding,op,data,package):
    matches=matching(package,data["effect_id"])
    rows=conn.execute("SELECT * FROM tycoon.reward WHERE selected_request=%s ORDER BY rule_id",
                     (op["request_id"],)).fetchall()
    draws=verify_draws(conn,binding["campaign_id"],op["request_id"])
    if (len(rows)!=len(matches) or len(draws)!=len(matches)
        or [public(r) for r in rows]!=op["receipt"].get("rewards",[])):
        raise StateError("reward selection verification failed")
    source=UUID(data["source_id"])
    for row,(rule_id,options,choices) in zip(rows,matches):
        identity=reward_id(binding,rule_id,source)
        draw=draws.get(identity)
        if (not draw or row["id"]!=identity or row["source_id"]!=source or row["rule_id"]!=rule_id
            or row["actor_id"]!=data["actor_id"] or row["selected_tick"]!=binding["tick"]
            or draw["choices"]!=choices or draw["stream"]!="system.rewards"
            or draw["purpose"]!=rule_id or draw["selected"]!=row["outcome_id"]):
            raise StateError("reward source verification failed")
        item=options[row["outcome_id"]]
        effect=item["effect"] if item["kind"]=="effect" else None
        automatic=effect is not None and item.get("delivery","consent")=="automatic"
        constraints={"allowed_effects":list(item["allowed_effects"])} if effect is None else None
        if (row["effect_id"]!=effect or row["specification"] is not None
            or row["constraints"]!=constraints or row["specified_request"] is not None
            or row["status"]!=("delivered" if automatic else "pending_activation" if effect else "pending_specification")
            or row["delivered_request"]!=(op["request_id"] if automatic else None)):
            raise StateError("reward entitlement verification failed")
        application=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",
                                 (identity,)).fetchone()
        if automatic:
            if (not application or application["actor_id"]!=row["actor_id"]
                or application["effect_id"]!=effect or application["request_id"]!=op["request_id"]
                or application["tick"]!=binding["tick"]):
                raise StateError("automatic reward delivery verification failed")
        elif application:
            raise StateError("undelivered reward effect applied")


@dataclass(frozen=True)
class ActivateReward:
    context: Context
    reward_id: UUID
    authority_ref: str

    def payload(self):
        if not isinstance(self.reward_id,UUID):
            raise StateError("invalid reward identity")
        return _payload(self,"activate_reward",reward_id=str(self.reward_id))


def plan_activation(conn,binding,request,package):
    package.require("system")
    row=conn.execute("SELECT * FROM tycoon.reward WHERE id=%s",(request.reward_id,)).fetchone()
    if not row or row["status"]!="pending_activation":
        raise StateError("reward is not awaiting activation")
    actor,effect,tick=row["actor_id"],row["effect_id"],binding["tick"]
    before=read(conn,package,actor,tick)
    after,changes=transition(package,before,effect,request.reward_id,tick)
    result=public({**row,"status":"delivered"})
    details={"kind":"reward_activation","reward":result,"actor_id":actor,
             "rank_changes":changes,"state_digest":digest(canonical(snapshot(package,after,tick)))}
    def apply():
        persist_transition(conn,request.context.request_id,actor,effect,request.reward_id,tick,before,after)
        if conn.execute("""UPDATE tycoon.reward SET status='delivered',delivered_request=%s
            WHERE id=%s AND status='pending_activation'""",
            (request.context.request_id,request.reward_id)).rowcount!=1:
            raise StateError("reward activation conflict")
    return tick,True,details,apply


def verify_activation(conn,binding,op,data,package):
    identity=UUID(data["reward_id"])
    r=op["receipt"]
    row=conn.execute("SELECT * FROM tycoon.reward WHERE id=%s",(identity,)).fetchone()
    applied=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",
                         (identity,)).fetchone()
    if (not row or not applied or row["status"]!="delivered"
        or row["delivered_request"]!=op["request_id"] or public(row)!=r["reward"]
        or row["actor_id"]!=r["actor_id"] or applied["actor_id"]!=row["actor_id"]
        or applied["effect_id"]!=row["effect_id"] or applied["request_id"]!=op["request_id"]
        or applied["tick"]!=binding["tick"]):
        raise StateError("reward activation verification failed")
    state=read(conn,package,row["actor_id"],binding["tick"])
    if digest(canonical(snapshot(package,state,binding["tick"])))!=r["state_digest"]:
        raise StateError("reward state verification failed")


def view(conn,package,actor_id,limit):
    package.require("system")
    text(actor_id)
    if type(limit) is not int or not 1<=limit<=100:
        raise StateError("invalid reward view limit")
    rows=conn.execute("""SELECT * FROM tycoon.reward WHERE actor_id=%s
        ORDER BY selected_tick DESC,id LIMIT %s""",(actor_id,limit+1)).fetchall()
    return {"rewards":[public(r) for r in rows[:limit]],"truncated":len(rows)>limit}


@dataclass(frozen=True)
class SpecifyReward:
    context: Context
    reward_id: UUID
    title: str
    description: str
    effect_id: str
    authority_ref: str

    def payload(self):
        if not isinstance(self.reward_id,UUID):
            raise StateError("invalid reward identity")
        title,description=text(self.title),text(self.description)
        if len(title)>120 or len(description)>2000:
            raise StateError("reward specification exceeds narrative limits")
        return _payload(self,"specify_reward",reward_id=str(self.reward_id),
                        title=title,description=description,effect_id=text(self.effect_id))


def plan_specification(conn,binding,request,package):
    package.require("system")
    row=conn.execute("SELECT * FROM tycoon.reward WHERE id=%s",(request.reward_id,)).fetchone()
    if not row or row["status"]!="pending_specification":
        raise StateError("reward is not awaiting specification")
    if not row["constraints"] or request.effect_id not in row["constraints"]["allowed_effects"]:
        raise StateError("reward effect outside frozen constraints")
    _,effects=definitions(package)
    if request.effect_id not in effects:
        raise StateError("unknown reward effect")
    spec={"title":request.title,"description":request.description,"effect_id":request.effect_id}
    result=public({**row,"specification":spec,"effect_id":request.effect_id,"status":"pending_activation"})
    def apply():
        if conn.execute("""UPDATE tycoon.reward SET specification=%s,effect_id=%s,
            specified_request=%s,status='pending_activation'
            WHERE id=%s AND status='pending_specification'""",
            (Jsonb(spec),request.effect_id,request.context.request_id,request.reward_id)).rowcount!=1:
            raise StateError("reward specification conflict")
    return binding["tick"],True,{"kind":"reward_specification","reward":result},apply


def verify_specification(conn,binding,op,data,package):
    identity=UUID(data["reward_id"])
    row=conn.execute("SELECT * FROM tycoon.reward WHERE id=%s",(identity,)).fetchone()
    spec={k:data[k] for k in ("title","description","effect_id")}
    if (not row or row["status"]!="pending_activation" or row["specified_request"]!=op["request_id"]
        or row["specification"]!=spec or row["effect_id"]!=data["effect_id"]
        or not row["constraints"] or data["effect_id"] not in row["constraints"]["allowed_effects"]
        or public(row)!=op["receipt"]["reward"] or row["delivered_request"] is not None):
        raise StateError("reward specification verification failed")
    draw=conn.execute("SELECT * FROM tycoon.rng_draw WHERE draw_id=%s",(identity,)).fetchone()
    source=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",
                        (row["source_id"],)).fetchone()
    if not draw or not source or draw["selected"]!=row["outcome_id"] or draw["request_id"]!=row["selected_request"]:
        raise StateError("reward frozen outcome verification failed")
    options=next((opts for rule,opts,_ in matching(package,source["effect_id"]) if rule==row["rule_id"]),None)
    if (not options or row["outcome_id"] not in options
        or options[row["outcome_id"]]["kind"]!="creative"
        or row["constraints"]!={"allowed_effects":list(options[row["outcome_id"]]["allowed_effects"])}
        or conn.execute("SELECT 1 FROM tycoon.progression_application WHERE source_id=%s",(identity,)).fetchone()
        or conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(op["request_id"],)).fetchone()):
        raise StateError("reward frozen constraints verification failed")
