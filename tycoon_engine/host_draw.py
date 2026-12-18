"""Actual discovery-time selection for Tycoon III's owned draw credits.

Uses the existing native private RNG and progression persistence. No draw occurs
at awakening, credit issuance, inspection or preview. Non-attribute outcomes
retain a committed pending specification; delivery adapters are not yet present.
"""
from dataclasses import dataclass
from collections.abc import Mapping
from fractions import Fraction
from uuid import UUID,uuid5

from .persistence import Context,StateError,canonical,digest,_payload
from .rng import RandomPlan,verify_draws,validate_choices
from .host import CLASSES,config as host_config,require_active,view as host_view
from .progression import definitions,exact,check_value,read,snapshot,persist_transition

ATTRIBUTE_EFFECT="@host_attribute_grant"


def config(package):
    if host_config(package) is None:
        raise StateError("host draw generator unavailable")
    g=package.configuration["system"].get("generator")
    keys={"version","themes","categories","rarities","rarity_weights","attribute_pool",
          "attribute_magnitudes","luck_baseline","weight_scale"}
    if not isinstance(g,Mapping) or set(g)!=keys or not isinstance(g["version"],str) or not g["version"]:
        raise StateError("invalid host generator configuration")
    themes=g["themes"]
    _,total=validate_choices(themes)
    if total!=10000 or set(g["categories"])!={k for k,_ in themes}:
        raise StateError("invalid theme distribution")
    for category in g["categories"].values():
        validate_choices([(k,1) for k in category])
    rarity=g["rarities"]
    if len(rarity)!=9 or len(set(rarity))!=9 or any(not isinstance(k,str) or not k for k in rarity):
        raise StateError("invalid intrinsic rarity order")
    if set(g["rarity_weights"])!=set(CLASSES):
        raise StateError("invalid class weights")
    for weights in g["rarity_weights"].values():
        if len(weights)!=len(rarity) or validate_choices(zip(rarity,weights))[1]!=10000:
            raise StateError("invalid rarity weights")
    defs,_=definitions(package)
    pool=g["attribute_pool"]
    if (not pool or tuple(sorted(set(pool)))!=tuple(pool)
        or any(k not in defs or defs[k]["kind"]!="attribute" for k in pool)
        or "LUCK" not in pool):
        raise StateError("invalid intrinsic attribute pool")
    magnitudes=g["attribute_magnitudes"]
    if len(magnitudes)!=len(rarity) or any(type(n) is not int or n<=0 for n in magnitudes):
        raise StateError("invalid attribute magnitude")
    if g["luck_baseline"]!=100 or g["weight_scale"]!=1000000000:
        raise StateError("invalid Luck normalization")
    return g


def rarity_choices(g,credit_class,luck):
    """Exact upper-tail odds tilt; preserve positive support in all nine tiers."""
    luck=exact(luck)
    if luck<=0 or credit_class not in CLASSES:
        raise StateError("invalid rarity context")
    weights=g["rarity_weights"][credit_class]
    n=g["weight_scale"]
    total=sum(weights)
    previous=n
    result=[]
    for k in range(1,9):
        p=Fraction(sum(weights[k:]),total)
        q=luck*p/(g["luck_baseline"]*(1-p)+luck*p)
        scaled=q*n
        tail=min(previous-1,max(9-k,scaled.numerator//scaled.denominator))
        result.append(previous-tail)
        previous=tail
    result.append(previous)
    choices=[[key,value] for key,value in zip(g["rarities"],result)]
    validate_choices(choices)
    return choices


def draw_identity(credit_id,axis):
    return uuid5(credit_id,canonical(["host_draw",axis]))


def purpose(g,credit_id,axis):
    return g["version"]+":"+str(credit_id)+":"+axis


def public(row):
    return {k:(str(v) if isinstance(v,UUID) else v) for k,v in row.items()
            if k in ("credit_id","selected_tick","generator_version","luck","theme","category",
                     "rarity","attribute_id","magnitude","status")}


def pending(conn,actor_id,limit=10):
    rows=conn.execute("""SELECT a.* FROM tycoon.system_award a JOIN tycoon.system_draw_credit c
        ON c.id=a.credit_id WHERE c.actor_id=%s AND a.status='pending_specification'
        AND NOT EXISTS (SELECT 1 FROM tycoon.system_award_specification s WHERE s.credit_id=a.credit_id)
        ORDER BY a.selected_tick,a.credit_id LIMIT %s""",(actor_id,limit+1)).fetchall()
    return {"awards":[public(r) for r in rows[:limit]],"truncated":len(rows)>limit}


@dataclass(frozen=True)
class ClaimCredit:
    context: Context
    actor_id: str
    credit_class: str
    authority_ref: str

    def payload(self):
        if self.credit_class not in CLASSES:
            raise StateError("invalid draw credit class")
        if not isinstance(self.actor_id,str) or not self.actor_id.strip():
            raise StateError("invalid draw actor")
        return _payload(self,"claim_credit",actor_id=self.actor_id,credit_class=self.credit_class)


def active_luck(package,state,tick):
    return max(Fraction(1),exact(snapshot(package,state,tick)["effective"]["LUCK"]))


def attribute_change(package,before,key,magnitude):
    defs,_=definitions(package)
    after=(before[0].copy(),before[1].copy(),before[2].copy())
    value=exact(after[0][key])+magnitude
    check_value(defs[key],value)
    after[0][key]=str(value)
    return after


def plan(conn,binding,request,package,*,issued_credit=None):
    g=config(package)
    actor=request.actor_id
    require_active(conn,package,actor)
    if pending(conn,actor,1)["awards"]:
        raise StateError("resolve committed pending award before another draw")
    credit=issued_credit if issued_credit is not None else conn.execute("""SELECT c.* FROM tycoon.system_draw_credit c
        JOIN tycoon.operation o ON o.request_id=c.source_request
        WHERE c.actor_id=%s AND c.credit_class=%s AND c.status='available' AND o.verified
        ORDER BY o.result_revision,c.source_ordinal,c.id LIMIT 1""",
        (actor,request.credit_class)).fetchone()
    if not credit:
        raise StateError("no available draw credit")
    cid=credit["id"]
    tick=binding["tick"]
    before=read(conn,package,actor,tick)
    luck=active_luck(package,before,tick)
    rng=RandomPlan(conn,binding["campaign_id"],request.context.request_id)
    def select(axis,choices):
        return rng.draw(draw_identity(cid,axis),"system.draw."+axis,purpose(g,cid,axis),choices)
    theme=select("theme",g["themes"])
    category=select("category",[(k,1) for k in g["categories"][theme]])
    rarity=select("rarity",rarity_choices(g,request.credit_class,luck))
    key=amount=None
    after=before
    if category=="attribute":
        key=select("attribute",[(k,1) for k in g["attribute_pool"]])
        amount=g["attribute_magnitudes"][g["rarities"].index(rarity)]
        after=attribute_change(package,before,key,amount)
    row=dict(credit_id=cid,selected_request=request.context.request_id,selected_tick=tick,
        generator_version=g["version"],luck=str(luck),theme=theme,category=category,rarity=rarity,
        attribute_id=key,magnitude=str(amount) if amount is not None else None,
        status="delivered" if key else "pending_specification")
    h=host_view(conn,package,actor)
    if issued_credit is None:
        h["credits"][request.credit_class]-=1
    elif (credit["actor_id"]!=actor or credit["credit_class"]!=request.credit_class
          or credit["source_request"]!=request.context.request_id or credit["status"]!="available"):
        raise StateError("invalid newly issued draw credit")
    details={"kind":"host_draw","award":public(row),"host":h,
             "before_digest":digest(canonical(snapshot(package,before,tick))),
             "state_digest":digest(canonical(snapshot(package,after,tick)))}
    def apply():
        rng.apply()
        if conn.execute("UPDATE tycoon.system_draw_credit SET status='consumed' WHERE id=%s AND status='available'",
                        (cid,)).rowcount!=1:
            raise StateError("draw credit already consumed")
        conn.execute("""INSERT INTO tycoon.system_award
            (credit_id,selected_request,selected_tick,generator_version,luck,theme,category,rarity,
             attribute_id,magnitude,status)
            VALUES (%(credit_id)s,%(selected_request)s,%(selected_tick)s,%(generator_version)s,%(luck)s,
                    %(theme)s,%(category)s,%(rarity)s,%(attribute_id)s,%(magnitude)s,%(status)s)""",row)
        if key:
            persist_transition(conn,request.context.request_id,actor,ATTRIBUTE_EFFECT,cid,tick,before,after)
    return tick,True,details,apply


def verify(conn,binding,op,data,package):
    g=config(package)
    actor=data["actor_id"]
    require_active(conn,package,actor)
    receipt=op["receipt"]
    row=conn.execute("SELECT * FROM tycoon.system_award WHERE selected_request=%s",
                     (op["request_id"],)).fetchone()
    if row is None or public(row)!=receipt["award"]:
        raise StateError("draw selection verification failed")
    cid=row["credit_id"]
    credit=conn.execute("SELECT * FROM tycoon.system_draw_credit WHERE id=%s",(cid,)).fetchone()
    tick=binding["tick"]
    if (not credit or credit["actor_id"]!=actor or credit["credit_class"]!=data["credit_class"]
        or credit["status"]!="consumed" or row["selected_tick"]!=tick
        or row["generator_version"]!=g["version"] or host_view(conn,package,actor)!=receipt["host"]):
        raise StateError("draw credit verification failed")
    draws=verify_draws(conn,binding["campaign_id"],op["request_id"])
    used=set()
    def check(axis,choices):
        identity=draw_identity(cid,axis)
        d=draws.get(identity)
        normalized,_=validate_choices(choices)
        if (not d or d["stream"]!="system.draw."+axis or d["purpose"]!=purpose(g,cid,axis)
            or d["choices"]!=normalized):
            raise StateError("draw input verification failed")
        used.add(identity)
        return d["selected"]
    theme=check("theme",g["themes"])
    category=check("category",[(k,1) for k in g["categories"][theme]])
    rarity=check("rarity",rarity_choices(g,data["credit_class"],row["luck"]))
    if (theme,category,rarity)!=(row["theme"],row["category"],row["rarity"]):
        raise StateError("draw classification verification failed")
    after=read(conn,package,actor,tick)
    before=(after[0].copy(),after[1].copy(),after[2].copy())
    applications=conn.execute("SELECT * FROM tycoon.progression_application WHERE request_id=%s",
                              (op["request_id"],)).fetchall()
    if category=="attribute":
        key=check("attribute",[(k,1) for k in g["attribute_pool"]])
        amount=g["attribute_magnitudes"][g["rarities"].index(rarity)]
        if (row["status"]!="delivered" or row["attribute_id"]!=key or row["magnitude"]!=str(amount)
            or len(applications)!=1 or applications[0]["source_id"]!=cid
            or applications[0]["actor_id"]!=actor or applications[0]["effect_id"]!=ATTRIBUTE_EFFECT
            or applications[0]["tick"]!=tick):
            raise StateError("attribute delivery verification failed")
        before[0][key]=str(exact(after[0][key])-amount)
        if attribute_change(package,before,key,amount)!=after:
            raise StateError("attribute change verification failed")
    elif row["status"]!="pending_specification" or row["attribute_id"] is not None or applications:
        raise StateError("pending award applied before specification")
    if (used!=set(draws) or str(active_luck(package,before,tick))!=row["luck"]
        or digest(canonical(snapshot(package,before,tick)))!=receipt["before_digest"]
        or digest(canonical(snapshot(package,after,tick)))!=receipt["state_digest"]):
        raise StateError("draw snapshot verification failed")
