"""Physical reward lots: authoritative title, exclusive local custody.

No invented valuation, splitting, consumption, arbitrary remote access or
automatic activation. GM attests actual reach and safe placement from facts.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5
from .persistence import Context,StateError,_payload
from .host import require_active
from .scene import opening_anchor

PHYSICAL_CATEGORIES=frozenset(("equipment","materials","medicine","spiritual_artifact",
                               "cultivation_resource","spiritual_medicine"))


def title_and_lot(actor,cid,rid,spec):
    asset_id="award."+str(uuid5(cid,"physical_lot"))
    title=dict(id=asset_id,owner_id=actor,name=spec["name"],category=spec["category"],
               valuation_currency=None,valuation_minor=None,valuation_tick=None,valuation_source=None)
    lot=dict(asset_id=asset_id,credit_id=cid,store_request=None,quantity=int(spec["quantity"]),unit=spec["unit"],
             condition=spec["effect"]["condition"],custody="system",location_id=None,updated_request=rid)
    return title,lot


def public(lot):
    return {**lot,"credit_id":str(lot["credit_id"]) if lot["credit_id"] else None,
            "store_request":str(lot["store_request"]) if lot["store_request"] else None,"updated_request":str(lot["updated_request"]),
            "quantity":str(int(lot["quantity"]))}


def award_receipt(title,lot):
    return {"kind":"physical_lot","asset":title,"lot":public(lot)}


def deliver(conn,title,lot):
    conn.execute("""INSERT INTO tycoon.asset
        (id,owner_id,name,category,valuation_currency,valuation_minor,valuation_tick,valuation_source)
        VALUES (%(id)s,%(owner_id)s,%(name)s,%(category)s,%(valuation_currency)s,%(valuation_minor)s,
                %(valuation_tick)s,%(valuation_source)s)""",title)
    conn.execute("""INSERT INTO tycoon.system_physical_lot
        (asset_id,credit_id,store_request,quantity,unit,condition,custody,location_id,updated_request)
        VALUES (%(asset_id)s,%(credit_id)s,%(store_request)s,%(quantity)s,%(unit)s,%(condition)s,%(custody)s,
                %(location_id)s,%(updated_request)s)""",lot)


def verify_award(conn,title,lot):
    actual=conn.execute("SELECT * FROM tycoon.asset WHERE id=%s",(title["id"],)).fetchone()
    stored=conn.execute("SELECT * FROM tycoon.system_physical_lot WHERE asset_id=%s",(title["id"],)).fetchone()
    if actual!=title or stored!=lot:
        raise StateError("physical award title or custody verification failed")


def list_lots(conn,actor,limit,offset):
    rows=conn.execute("""SELECT l.*,a.name,a.category FROM tycoon.system_physical_lot l
        JOIN tycoon.asset a ON a.id=l.asset_id WHERE a.owner_id=%s AND l.quantity>0
        ORDER BY l.asset_id LIMIT %s OFFSET %s""",(actor,limit+1,offset)).fetchall()
    return {"lots":[public(r) for r in rows[:limit]],"lots_truncated":len(rows)>limit}


@dataclass(frozen=True)
class MoveCustody:
    context: Context
    actor_id: str
    asset_id: str
    direction: str
    evidence_id: UUID
    authority_ref: str

    def payload(self):
        if (self.direction not in ("deposit","retrieve") or not isinstance(self.evidence_id,UUID)
            or any(not isinstance(s,str) or not s.strip() for s in (self.actor_id,self.asset_id))):
            raise StateError("invalid custody operation")
        return _payload(self,"move_host_custody",actor_id=self.actor_id,asset_id=self.asset_id,
                        direction=self.direction,evidence_id=str(self.evidence_id))


def terms(conn,binding,package,data,rid,revision):
    actor=data["actor_id"]
    require_active(conn,package,actor)
    lot=conn.execute("""SELECT l.* FROM tycoon.system_physical_lot l
        JOIN tycoon.asset a ON a.id=l.asset_id WHERE l.asset_id=%s AND a.owner_id=%s""",
        (data["asset_id"],actor)).fetchone()
    if not lot:
        raise StateError("custody requires owned physical lot")
    anchor=conn.execute("SELECT location,participants FROM tycoon.scene_anchor").fetchone() or opening_anchor(package)
    if not anchor or actor not in anchor["participants"]:
        raise StateError("custody requires current host presence")
    location=anchor["location"]
    eid=UUID(data["evidence_id"])
    evidence=conn.execute("""SELECT f.tick,o.verified,o.generation,o.result_revision
        FROM tycoon.narrative_fact f JOIN tycoon.operation o ON o.request_id=f.fact_id
        WHERE f.fact_id=%s""",(eid,)).fetchone()
    if (not evidence or not evidence["verified"] or evidence["generation"]!=binding["generation"]
        or evidence["result_revision"]>revision or evidence["tick"]!=binding["tick"]):
        raise StateError("custody requires verified current reach and safety evidence")
    event=dict(request_id=rid,asset_id=data["asset_id"],actor_id=actor,tick=binding["tick"],
               direction=data["direction"],location_id=location,evidence_id=eid)
    return lot,event


def expected_after(lot,event):
    stored=event["direction"]=="deposit"
    return {**lot,"custody":"system" if stored else "world",
            "location_id":None if stored else event["location_id"],"updated_request":event["request_id"]}


def plan(conn,binding,request,package):
    import json
    lot,event=terms(conn,binding,package,json.loads(request.payload()),request.context.request_id,request.context.revision)
    if request.direction=="deposit":
        if lot["custody"]!="world" or lot["location_id"]!=event["location_id"]:
            raise StateError("deposit requires local world custody")
    elif lot["custody"]!="system":
        raise StateError("retrieval requires exclusive System custody")
    if conn.execute("""SELECT 1 FROM tycoon.system_custody_event WHERE evidence_id=%s
        UNION ALL SELECT 1 FROM tycoon.system_resource_use WHERE evidence_id=%s""",
        (event["evidence_id"],event["evidence_id"])).fetchone():
        raise StateError("custody evidence already used")
    after=expected_after(lot,event)
    def apply():
        conn.execute("""INSERT INTO tycoon.system_custody_event
            (request_id,asset_id,actor_id,tick,direction,location_id,evidence_id)
            VALUES (%(request_id)s,%(asset_id)s,%(actor_id)s,%(tick)s,%(direction)s,%(location_id)s,%(evidence_id)s)""",event)
        conn.execute("""UPDATE tycoon.system_physical_lot SET custody=%(custody)s,
            location_id=%(location_id)s,updated_request=%(updated_request)s WHERE asset_id=%(asset_id)s""",after)
    return binding["tick"],True,{"kind":"host_custody","custody":public(after)},apply


def verify(conn,binding,op,data,package):
    lot,event=terms(conn,binding,package,data,op["request_id"],op["base_revision"])
    stored=conn.execute("SELECT * FROM tycoon.system_custody_event WHERE request_id=%s",(op["request_id"],)).fetchone()
    if stored!=event or expected_after(lot,event)!=lot or op["receipt"]["custody"]!=public(lot):
        raise StateError("custody verification failed")
    # Reconstruct the previous exclusive custody from the last verified event
    # or original award delivery. No duplicate deposit or retrieval.
    prior=conn.execute("""SELECT e.* FROM tycoon.system_custody_event e
        JOIN tycoon.operation o ON o.request_id=e.request_id
        WHERE e.asset_id=%s AND e.request_id<>%s AND o.verified
        ORDER BY o.result_revision DESC LIMIT 1""",(lot["asset_id"],op["request_id"])).fetchone()
    if (event["direction"]=="retrieve" and prior and prior["direction"]!="deposit"
        or event["direction"]=="deposit" and (not prior or prior["direction"]!="retrieve"
                                               or prior["location_id"]!=event["location_id"])):
        raise StateError("previous custody verification failed")
    from .host_offers import verify_no_reward
    verify_no_reward(conn,op["request_id"])
