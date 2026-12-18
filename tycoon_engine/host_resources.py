"""Prospectively specified known skill resources, point settlement and actual use.

This is the direct, fixed skill-effect adapter, not training-time or
cultivation refinement. No XP is earned for a directly System-granted effect.
All quantities and prices are exact. No unseen store stock is pre-generated.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5
from .persistence import Context,StateError,canonical,digest,_payload
from .host import require_active,view as host_view,read as host_read
from .host_choices import point_balance
from .host_draw import config as generator_config
from .host_custody import public as lot_public,deliver,verify_award
from .progression import definitions,exact,read,check_value,snapshot,persist_transition
from .scene import opening_anchor

FACTORS=(1,3,10,30,100,300,1000,3000,10000)
EFFECT="@host_resource_use"


def label(value):
    if not isinstance(value,str) or not value.strip() or len(value)>4000:
        raise StateError("invalid resource terms")
    return value


def positive(n):
    if type(n) is not int or n<=0:
        raise StateError("positive integer resource quantity required")
    return n


def unit_price(package,rarity):
    rarities=generator_config(package)["rarities"]
    if rarity not in rarities:
        raise StateError("unknown resource rarity")
    return 10*FACTORS[rarities.index(rarity)]


def public(row):
    return {**{k:v for k,v in row.items() if k!="request_id"},
            "unit_price":str(int(row["unit_price"]))}


@dataclass(frozen=True)
class RegisterResource:
    context: Context
    actor_id: str
    offer_id: str
    name: str
    rarity: str
    unit: str
    skill_id: str
    points_per_unit: str
    condition: str
    requirements: str
    unique_item: bool
    authority_ref: str

    def payload(self):
        if type(self.unique_item) is not bool:
            raise StateError("invalid resource uniqueness")
        return _payload(self,"register_host_resource",actor_id=label(self.actor_id),
            offer_id=label(self.offer_id),name=label(self.name),rarity=label(self.rarity),
            unit=label(self.unit),skill_id=label(self.skill_id),
            points_per_unit=label(self.points_per_unit),condition=label(self.condition),
            requirements=label(self.requirements),unique_item=self.unique_item)


def offer_terms(package,data,rid,tick):
    d=definitions(package)[0].get(data["skill_id"],{})
    value=exact(data["points_per_unit"])
    if d.get("kind") not in ("skill","resource") or value<=0 or str(value)!=data["points_per_unit"]:
        raise StateError("resource requires exact defined progression effect")
    if d["kind"]=="resource" and not any(m.get("rate_policy",{}).get("kind")=="cultivation"
        and data["skill_id"] in m["rate_policy"]["outputs"] and "resource_yield" in m
        for m in package.configuration["progression"].get("methods",{}).values()):
        raise StateError("resource requires registered cultivation conversion")
    row=dict(id=data["offer_id"],actor_id=data["actor_id"],request_id=rid,tick=tick,
        **{k:data[k] for k in ("name","rarity","unit","skill_id","points_per_unit","condition","requirements","unique_item")},
        unit_price=unit_price(package,data["rarity"]))
    row["terms_digest"]=digest(canonical(public(row)))
    return row


def plan_register(conn,binding,request,package):
    import json
    require_active(conn,package,request.actor_id)
    row=offer_terms(package,json.loads(request.payload()),request.context.request_id,binding["tick"])
    if conn.execute("SELECT 1 FROM tycoon.system_resource_offer WHERE id=%s",(row["id"],)).fetchone():
        raise StateError("resource offer already registered")
    def apply():
        conn.execute("""INSERT INTO tycoon.system_resource_offer
            (id,actor_id,request_id,tick,name,rarity,unit,skill_id,points_per_unit,condition,requirements,unique_item,unit_price,terms_digest)
            VALUES (%(id)s,%(actor_id)s,%(request_id)s,%(tick)s,%(name)s,%(rarity)s,%(unit)s,%(skill_id)s,
                    %(points_per_unit)s,%(condition)s,%(requirements)s,%(unique_item)s,%(unit_price)s,%(terms_digest)s)""",row)
    return binding["tick"],True,{"kind":"host_resource_offer","resource_offer":public(row)},apply


def verify_register(conn,binding,op,data,package):
    require_active(conn,package,data["actor_id"])
    expected=offer_terms(package,data,op["request_id"],binding["tick"])
    row=conn.execute("SELECT * FROM tycoon.system_resource_offer WHERE id=%s",(expected["id"],)).fetchone()
    if row!=expected or op["receipt"]["resource_offer"]!=public(expected):
        raise StateError("resource offer verification failed")
    from .host_offers import verify_no_reward
    verify_no_reward(conn,op["request_id"])


def catalog(conn,actor,limit=10,offset=0):
    rows=conn.execute("""SELECT r.* FROM tycoon.system_resource_offer r
        JOIN tycoon.operation o ON o.request_id=r.request_id
        WHERE r.actor_id=%s AND o.verified AND (NOT r.unique_item OR NOT EXISTS
          (SELECT 1 FROM tycoon.system_store_purchase p WHERE p.actor_id=r.actor_id AND p.item='resource:'||r.id))
        ORDER BY r.tick,r.id LIMIT %s OFFSET %s""",(actor,limit+1,offset)).fetchall()
    return {"resource_offers":[public(r) for r in rows[:limit]],"truncated":len(rows)>limit}


@dataclass(frozen=True)
class BuyResource:
    context: Context
    actor_id: str
    offer_id: str
    terms_digest: str
    quantity: int
    authority_ref: str

    def payload(self):
        return _payload(self,"buy_host_resource",actor_id=label(self.actor_id),offer_id=label(self.offer_id),
                        terms_digest=label(self.terms_digest),quantity=str(positive(self.quantity)))


def purchase_terms(conn,binding,package,data,rid):
    actor=data["actor_id"]
    require_active(conn,package,actor)
    offer=conn.execute("""SELECT r.* FROM tycoon.system_resource_offer r
        JOIN tycoon.operation o ON o.request_id=r.request_id
        WHERE r.id=%s AND r.actor_id=%s AND o.verified""",(data["offer_id"],actor)).fetchone()
    if not offer or offer["terms_digest"]!=data["terms_digest"]:
        raise StateError("unknown or changed resource terms")
    q=positive(int(data["quantity"]))
    item="resource:"+offer["id"]
    if offer["unique_item"] and (q!=1 or conn.execute("""SELECT 1 FROM tycoon.system_store_purchase
        WHERE actor_id=%s AND item=%s AND request_id<>%s""",(actor,item,rid)).fetchone()):
        raise StateError("unique resource already purchased or invalid quantity")
    price=unit_price(package,offer["rarity"])
    if int(offer["unit_price"])!=price:
        raise StateError("resource price mismatch")
    purchase=dict(request_id=rid,actor_id=actor,tick=binding["tick"],item=item,quantity=q,
                  unit_price=price,total_points=q*price,attribute_id=None)
    aid="store."+str(uuid5(rid,"physical_lot"))
    title=dict(id=aid,owner_id=actor,name=offer["name"],category=("cultivation_resource" if definitions(package)[0][offer["skill_id"]]["kind"]=="resource" else "skill_resource"),
               valuation_currency=None,valuation_minor=None,valuation_tick=None,valuation_source=None)
    lot=dict(asset_id=aid,credit_id=None,store_request=rid,quantity=q,unit=offer["unit"],
        condition=offer["condition"],custody="system",location_id=None,updated_request=rid)
    return offer,purchase,title,lot


def purchase_public(offer,purchase,title,lot):
    return dict(offer_id=offer["id"],terms_digest=offer["terms_digest"],quantity=str(purchase["quantity"]),
        unit_price=str(purchase["unit_price"]),total_points=str(purchase["total_points"]),
        asset=title,lot=lot_public(lot))


def plan_buy(conn,binding,request,package):
    import json
    offer,purchase,title,lot=purchase_terms(conn,binding,package,json.loads(request.payload()),request.context.request_id)
    actor=request.actor_id
    h=host_view(conn,package,actor)
    if int(h["sp"])!=point_balance(conn,package,actor):
        raise StateError("host points do not reconcile")
    if int(h["sp"])<purchase["total_points"]:
        raise StateError("insufficient store points")
    h["sp"]=str(int(h["sp"])-purchase["total_points"])
    def apply():
        conn.execute("""INSERT INTO tycoon.system_store_purchase
            (request_id,actor_id,tick,item,quantity,unit_price,total_points,attribute_id)
            VALUES (%(request_id)s,%(actor_id)s,%(tick)s,%(item)s,%(quantity)s,%(unit_price)s,%(total_points)s,%(attribute_id)s)""",purchase)
        conn.execute("UPDATE tycoon.system_host SET sp=%s WHERE actor_id=%s",(int(h["sp"]),actor))
        deliver(conn,title,lot)
    return binding["tick"],True,{"kind":"host_resource_purchase","resource_purchase":purchase_public(offer,purchase,title,lot),"host":h},apply


def verify_buy(conn,binding,op,data,package):
    offer,purchase,title,lot=purchase_terms(conn,binding,package,data,op["request_id"])
    row=conn.execute("SELECT * FROM tycoon.system_store_purchase WHERE request_id=%s",(op["request_id"],)).fetchone()
    h=host_view(conn,package,data["actor_id"])
    if (row!=purchase or op["receipt"]["resource_purchase"]!=purchase_public(offer,purchase,title,lot)
        or op["receipt"]["host"]!=h or int(h["sp"])!=point_balance(conn,package,data["actor_id"])):
        raise StateError("resource purchase verification failed")
    verify_award(conn,title,lot)
    from .host_offers import verify_no_reward
    verify_no_reward(conn,op["request_id"])


@dataclass(frozen=True)
class UseResource:
    context: Context
    actor_id: str
    asset_id: str
    quantity: int
    evidence_id: UUID
    authority_ref: str
    method_id: str | None = None

    def payload(self):
        if not isinstance(self.evidence_id,UUID):
            raise StateError("invalid resource use evidence")
        fields=dict(actor_id=label(self.actor_id),asset_id=label(self.asset_id),
                        quantity=str(positive(self.quantity)),evidence_id=str(self.evidence_id))
        if self.method_id is not None:
            fields["method_id"]=label(self.method_id)
        return _payload(self,"use_host_resource",**fields)


def use_terms(conn,binding,package,data,revision):
    actor=data["actor_id"]
    require_active(conn,package,actor)
    lot=conn.execute("""SELECT l.* FROM tycoon.system_physical_lot l JOIN tycoon.asset a ON a.id=l.asset_id
        WHERE l.asset_id=%s AND a.owner_id=%s""",(data["asset_id"],actor)).fetchone()
    if not lot:
        raise StateError("owned defined resource required")
    if lot["store_request"] is not None:
        offer=conn.execute("""SELECT r.*,p.quantity AS original_quantity FROM tycoon.system_resource_offer r
            JOIN tycoon.system_store_purchase p ON p.item='resource:'||r.id
            JOIN tycoon.operation o ON o.request_id=p.request_id
            WHERE p.request_id=%s AND o.verified""",(lot["store_request"],)).fetchone()
    else:
        from .host_specification import selected,validate_spec
        award=conn.execute("""SELECT s.* FROM tycoon.system_award_specification s
            JOIN tycoon.operation o ON o.request_id=s.request_id
            WHERE s.credit_id=%s AND o.verified AND s.delivery_status='delivered'""",(lot["credit_id"],)).fetchone()
        offer=None
        if award:
            spec=validate_spec(award["specification"],selected(conn,award["actor_id"],lot["credit_id"]))
            if award["specification_digest"]!=digest(canonical(spec)):
                raise StateError("award specification digest mismatch")
            effect=spec["effect"]
            c=effect.get("conversion")
            if effect["kind"]=="physical_lot" and c and award["delivery"]["lot"]["asset_id"]==lot["asset_id"]:
                offer=dict(skill_id=c["definition_id"],points_per_unit=c["units_per_item"],original_quantity=int(spec["quantity"]))
    if not offer:
        raise StateError("missing verified resource provenance")
    if definitions(package)[0].get(offer["skill_id"],{}).get("kind") not in ("resource","skill"):
        raise StateError("resource conversion definition not registered")
    anchor=conn.execute("SELECT location,participants FROM tycoon.scene_anchor").fetchone() or opening_anchor(package)
    eid=UUID(data["evidence_id"])
    fact=conn.execute("""SELECT f.tick,o.verified,o.generation,o.result_revision
        FROM tycoon.narrative_fact f JOIN tycoon.operation o ON o.request_id=f.fact_id
        WHERE f.fact_id=%s""",(eid,)).fetchone()
    if (not anchor or actor not in anchor["participants"] or not fact or not fact["verified"]
        or fact["generation"]!=binding["generation"] or fact["result_revision"]>revision
        or fact["tick"]!=binding["tick"]):
        raise StateError("resource use requires verified current access and compatibility evidence")
    return lot,offer,anchor["location"],eid


def apply_effect(package,before,key,delta):
    after=tuple(v.copy() for v in before)
    value=exact(before[0][key])+delta
    check_value(definitions(package)[0][key],value)
    after[0][key]=str(value)
    return after


def conversion_delta(conn,package,data,offer,before,q):
    key=offer["skill_id"]
    delta=exact(offer["points_per_unit"])*q
    method_id=data.get("method_id")
    if definitions(package)[0][key]["kind"]=="skill":
        if method_id is not None:
            raise StateError("fixed skill grants cannot use cultivation assistance")
        return delta
    method=package.configuration["progression"].get("methods",{}).get(method_id,{})
    if (method.get("rate_policy",{}).get("kind")!="cultivation" or key not in method["rate_policy"]["outputs"]
        or "resource_yield" not in method or method.get("knowledge") not in before[2]):
        raise StateError("learned compatible resource conversion method required")
    from .breakthrough import rules,eligible
    if any(rule.get("cultivation",{}).get("refinement")==key and eligible(before,rule)
           for rule in rules(package).values()):
        raise StateError("cultivation breakthrough decision required before further conversion")
    delta*=exact(method["resource_yield"])
    if method.get("system_guided"):
        from .advancement_rate import guided_multiplier
        h=host_read(conn,package,data["actor_id"])
        delta*=guided_multiplier("cultivation",int(h["level"]),int(h["evolution"]))
    return delta


def converted_state(package,before,key,delta,rid,tick):
    after=apply_effect(package,before,key,delta)
    if definitions(package)[0][key]["kind"]=="resource":
        from .breakthrough import cultivation_minor_changes
        from .progression import apply_changes
        changes=cultivation_minor_changes(package,after,key)
        if changes:
            after,_=apply_changes(package,after,changes,rid,tick)
    return after


def use_record(binding,actor,lot,offer,eid,rid,q,before,after,package):
    return dict(request_id=rid,actor_id=actor,asset_id=lot["asset_id"],evidence_id=eid,tick=binding["tick"],
        quantity=q,before_quantity=int(lot["quantity"]),skill_id=offer["skill_id"],
        points_delta=str(exact(after[0][offer["skill_id"]])-exact(before[0][offer["skill_id"]])) ,
        before_digest=digest(canonical(snapshot(package,before,binding["tick"]))),
        after_digest=digest(canonical(snapshot(package,after,binding["tick"]))))


def after_lot(lot,q,rid):
    remaining=int(lot["quantity"])-q
    return {**lot,"quantity":remaining,"custody":"world" if remaining else "consumed",
            "location_id":lot["location_id"] if remaining else None,"updated_request":rid}


def use_public(record,lot):
    return {"use":{**{k:str(v) if isinstance(v,UUID) else v for k,v in record.items()},
                   "quantity":str(record["quantity"]),"before_quantity":str(record["before_quantity"])},
            "lot":lot_public(lot)}


def plan_use(conn,binding,request,package):
    import json
    data=json.loads(request.payload())
    lot,offer,location,eid=use_terms(conn,binding,package,data,request.context.revision)
    q=request.quantity
    if lot["custody"]!="world" or lot["location_id"]!=location or q>int(lot["quantity"]):
        raise StateError("resource use requires sufficient locally retrieved quantity")
    if conn.execute("""SELECT 1 FROM tycoon.system_resource_use WHERE evidence_id=%s
        UNION ALL SELECT 1 FROM tycoon.system_custody_event WHERE evidence_id=%s""",(eid,eid)).fetchone():
        raise StateError("resource use evidence already used")
    rid=request.context.request_id
    before=read(conn,package,request.actor_id,binding["tick"])
    delta=conversion_delta(conn,package,data,offer,before,q)
    after=converted_state(package,before,offer["skill_id"],delta,rid,binding["tick"])
    record=use_record(binding,request.actor_id,lot,offer,eid,rid,q,before,after,package)
    remaining=after_lot(lot,q,rid)
    def apply():
        conn.execute("""INSERT INTO tycoon.system_resource_use
            (request_id,actor_id,asset_id,evidence_id,tick,quantity,before_quantity,skill_id,points_delta,before_digest,after_digest)
            VALUES (%(request_id)s,%(actor_id)s,%(asset_id)s,%(evidence_id)s,%(tick)s,%(quantity)s,
                    %(before_quantity)s,%(skill_id)s,%(points_delta)s,%(before_digest)s,%(after_digest)s)""",record)
        conn.execute("""UPDATE tycoon.system_physical_lot SET quantity=%(quantity)s,custody=%(custody)s,
            location_id=%(location_id)s,updated_request=%(updated_request)s WHERE asset_id=%(asset_id)s""",remaining)
        persist_transition(conn,rid,request.actor_id,EFFECT,rid,binding["tick"],before,after)
    receipt={"kind":"host_resource_use","resource_use":use_public(record,remaining)}
    if data.get("method_id") is not None:
        receipt["conversion_before"]={k:v for k,v in before[0].items() if v!=after[0][k]}
    return binding["tick"],True,receipt,apply


def verify_use(conn,binding,op,data,package):
    rid=op["request_id"]
    lot,offer,location,eid=use_terms(conn,binding,package,data,op["base_revision"])
    q=int(data["quantity"])
    row=conn.execute("SELECT * FROM tycoon.system_resource_use WHERE request_id=%s",(rid,)).fetchone()
    purchased=offer["original_quantity"]
    prior=conn.execute("""SELECT COALESCE(sum(quantity),0) AS n FROM tycoon.system_resource_use
        WHERE asset_id=%s AND request_id<>%s""",(lot["asset_id"],rid)).fetchone()["n"]
    prior_lot={**lot,"quantity":int(purchased-prior),"custody":"world","location_id":location}
    after=read(conn,package,data["actor_id"],binding["tick"])
    before=tuple(v.copy() for v in after)
    key=offer["skill_id"]
    if data.get("method_id") is not None:
        prior=op["receipt"].get("conversion_before",{})
        if key not in prior or set(prior)-set(before[0]):
            raise StateError("missing conversion opening values")
        before[0].update(prior)
    else:
        before[0][key]=str(exact(after[0][key])-exact(offer["points_per_unit"])*q)
    delta=conversion_delta(conn,package,data,offer,before,q)
    record=use_record(binding,data["actor_id"],prior_lot,offer,eid,rid,q,before,after,package)
    apps=conn.execute("SELECT * FROM tycoon.progression_application WHERE request_id=%s",(rid,)).fetchall()
    if (row!=record or q>prior_lot["quantity"] or after_lot(prior_lot,q,rid)!=lot
        or converted_state(package,before,key,delta,rid,binding["tick"])!=after
        or apps!=[dict(source_id=rid,request_id=rid,actor_id=data["actor_id"],effect_id=EFFECT,tick=binding["tick"])]
        or op["receipt"]["resource_use"]!=use_public(record,lot)):
        raise StateError("resource use verification failed")
    if conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(rid,)).fetchone():
        raise StateError("resource use cannot draw")
    if conn.execute("SELECT 1 FROM tycoon.system_earned_xp WHERE request_id=%s",(rid,)).fetchone():
        raise StateError("direct resource effect cannot earn independent XP")
