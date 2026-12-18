"""Voluntary daily claims and known SP purchases. No preview draws, no XP."""
from collections.abc import Mapping
from dataclasses import dataclass
from uuid import uuid5
from .persistence import Context,StateError,canonical,digest,_payload
from .host import config as host_config,read as host_read,require_active,view as host_view
from .host_daily import day_index
from .host_draw import (ClaimCredit,config as generator_config,attribute_change,
                        plan as plan_draw,verify as verify_draw)
from .progression import read,snapshot,persist_transition,exact

STORE_EFFECT="@host_store_enhancement"


def store_config(package):
    c=package.configuration["system"].get("store")
    if (not isinstance(c,Mapping) or set(c)!={"attribute","standard","premium","supreme"}
        or any(type(v) is not int or v<=0 for v in c.values())):
        raise StateError("invalid host store prices")
    return c


def point_balance(conn,package,actor):
    """Current slice: initial points + daily points - verified store costs."""
    c=host_config(package)
    daily=conn.execute("SELECT COALESCE(sum(points),0) AS n FROM tycoon.system_day WHERE actor_id=%s",(actor,)).fetchone()["n"]
    spent=conn.execute("SELECT COALESCE(sum(total_points),0) AS n FROM tycoon.system_store_purchase WHERE actor_id=%s",(actor,)).fetchone()["n"]
    minted=conn.execute("SELECT COALESCE(sum(points_minted),0) AS n FROM tycoon.system_spend_adjustment WHERE actor_id=%s",(actor,)).fetchone()["n"]
    earned=conn.execute("SELECT COALESCE(sum(points_minted),0) AS n FROM tycoon.system_earned_xp WHERE actor_id=%s",(actor,)).fetchone()["n"]
    return int(c["sp"]+daily+minted+earned-spent)


def insert_credit(conn,credit):
    conn.execute("""INSERT INTO tycoon.system_draw_credit
        (id,actor_id,credit_class,source_request,source_ordinal,status)
        VALUES (%(id)s,%(actor_id)s,%(credit_class)s,%(source_request)s,%(source_ordinal)s,%(status)s)""",credit)


def credit_for(source,request_id,actor,kind,ordinal=0):
    return dict(id=uuid5(source,canonical(["credit",ordinal])),actor_id=actor,credit_class=kind,
                source_request=request_id,source_ordinal=ordinal,status="available")


@dataclass(frozen=True)
class DailySignIn:
    context: Context
    actor_id: str
    retain: bool
    authority_ref: str

    def payload(self):
        if not isinstance(self.actor_id,str) or not self.actor_id.strip() or type(self.retain) is not bool:
            raise StateError("invalid sign-in terms")
        return _payload(self,"daily_sign_in",actor_id=self.actor_id,retain=self.retain)


def sign_in_terms(binding,request_id,actor,day,retain):
    source=uuid5(binding["campaign_id"],canonical(["daily_sign_in",actor,day]))
    credit=credit_for(source,request_id,actor,"standard")
    public=dict(day_index=day,tick=binding["tick"],credit_id=str(credit["id"]),retained=retain)
    return credit,public


def plan_sign_in(conn,binding,request,package):
    actor=request.actor_id
    require_active(conn,package,actor)
    h=host_read(conn,package,actor)
    day=day_index(h["awakening_tick"],binding["tick"])
    if conn.execute("SELECT 1 FROM tycoon.system_sign_in WHERE actor_id=%s AND day_index=%s",(actor,day)).fetchone():
        raise StateError("daily sign-in already claimed")
    credit,public=sign_in_terms(binding,request.context.request_id,actor,day,request.retain)
    if request.retain:
        hv=host_view(conn,package,actor)
        hv["credits"]["standard"]+=1
        details={"kind":"host_sign_in","sign_in":public,"host":hv}
        draw_apply=None
    else:
        draw=ClaimCredit(request.context,actor,"standard",request.authority_ref)
        _,_,details,draw_apply=plan_draw(conn,binding,draw,package,issued_credit=credit)
        details.update(kind="host_sign_in",sign_in=public)
    def apply():
        insert_credit(conn,credit)
        conn.execute("INSERT INTO tycoon.system_sign_in VALUES (%s,%s,%s,%s,%s,%s)",
                     (actor,day,binding["tick"],request.context.request_id,credit["id"],request.retain))
        if draw_apply:
            draw_apply()
    return binding["tick"],True,details,apply


def verify_sign_in(conn,binding,op,data,package):
    actor=data["actor_id"]
    require_active(conn,package,actor)
    h=host_read(conn,package,actor)
    day=day_index(h["awakening_tick"],binding["tick"])
    credit,public=sign_in_terms(binding,op["request_id"],actor,day,data["retain"])
    row=conn.execute("SELECT * FROM tycoon.system_sign_in WHERE request_id=%s",(op["request_id"],)).fetchone()
    stored=conn.execute("SELECT * FROM tycoon.system_draw_credit WHERE id=%s",(credit["id"],)).fetchone()
    expected=dict(actor_id=actor,day_index=day,tick=binding["tick"],request_id=op["request_id"],
                  credit_id=credit["id"],retained=data["retain"])
    receipt=op["receipt"]
    if (row!=expected or stored!={**credit,"status":"available" if data["retain"] else "consumed"}
        or receipt["sign_in"]!=public or receipt["host"]!=host_view(conn,package,actor)):
        raise StateError("sign-in verification failed")
    if data["retain"]:
        if conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(op["request_id"],)).fetchone() or "award" in receipt:
            raise StateError("retained sign-in must not draw")
    else:
        if receipt.get("award",{}).get("credit_id")!=str(credit["id"]):
            raise StateError("sign-in selected wrong credit")
        verify_draw(conn,binding,op,{**data,"credit_class":"standard"},package)


@dataclass(frozen=True)
class StorePurchase:
    context: Context
    actor_id: str
    item: str
    quantity: int
    attribute_id: str|None
    authority_ref: str

    def payload(self):
        if (not isinstance(self.actor_id,str) or not self.actor_id.strip()
            or self.item not in ("attribute","standard","premium","supreme")
            or type(self.quantity) is not int or self.quantity<=0
            or (self.item=="attribute")!=(self.attribute_id is not None)):
            raise StateError("invalid store purchase")
        return _payload(self,"host_store_purchase",actor_id=self.actor_id,item=self.item,
                        quantity=str(self.quantity),attribute_id=self.attribute_id)


def store_terms(package,data):
    item=data["item"]
    quantity=int(data["quantity"])
    price=store_config(package)[item]
    key=data["attribute_id"]
    if item=="attribute" and key not in generator_config(package)["attribute_pool"]:
        raise StateError("ineligible enhancement attribute")
    return quantity,price,quantity*price


def store_public(data,quantity,price,total):
    return dict(item=data["item"],quantity=str(quantity),unit_price=str(price),
                total_points=str(total),attribute_id=data["attribute_id"])


def plan_store(conn,binding,request,package):
    import json
    data=json.loads(request.payload())
    actor=request.actor_id
    require_active(conn,package,actor)
    h=host_read(conn,package,actor)
    quantity,price,total=store_terms(package,data)
    if int(h["sp"])!=point_balance(conn,package,actor):
        raise StateError("host points do not reconcile")
    if int(h["sp"])<total:
        raise StateError("insufficient store points")
    tick=binding["tick"]
    source=request.context.request_id
    hv=host_view(conn,package,actor)
    hv["sp"]=str(int(h["sp"])-total)
    before=read(conn,package,actor,tick)
    after=before
    if request.item=="attribute":
        after=attribute_change(package,before,request.attribute_id,quantity)
    else:
        hv["credits"][request.item]+=quantity
    details={"kind":"host_store","store":store_public(data,quantity,price,total),"host":hv,
        "before_digest":digest(canonical(snapshot(package,before,tick))),
        "state_digest":digest(canonical(snapshot(package,after,tick)))}
    def apply():
        conn.execute("""INSERT INTO tycoon.system_store_purchase
            (request_id,actor_id,tick,item,quantity,unit_price,total_points,attribute_id)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s)""",
            (source,actor,tick,request.item,quantity,price,total,request.attribute_id))
        conn.execute("UPDATE tycoon.system_host SET sp=%s WHERE actor_id=%s",(int(hv["sp"]),actor))
        if request.item=="attribute":
            persist_transition(conn,source,actor,STORE_EFFECT,source,tick,before,after)
        else:
            for ordinal in range(quantity):
                insert_credit(conn,credit_for(source,source,actor,request.item,ordinal))
    return tick,True,details,apply


def verify_store(conn,binding,op,data,package):
    actor=data["actor_id"]
    require_active(conn,package,actor)
    quantity,price,total=store_terms(package,data)
    tick=binding["tick"]
    source=op["request_id"]
    row=conn.execute("SELECT * FROM tycoon.system_store_purchase WHERE request_id=%s",(source,)).fetchone()
    expected=dict(request_id=source,actor_id=actor,tick=tick,item=data["item"],quantity=quantity,
                  unit_price=price,total_points=total,attribute_id=data["attribute_id"])
    receipt=op["receipt"]
    if (row!=expected or receipt["store"]!=store_public(data,quantity,price,total)
        or receipt["host"]!=host_view(conn,package,actor)
        or int(receipt["host"]["sp"])!=point_balance(conn,package,actor)):
        raise StateError("store consideration verification failed")
    credits=conn.execute("SELECT * FROM tycoon.system_draw_credit WHERE source_request=%s ORDER BY source_ordinal",(source,)).fetchall()
    apps=conn.execute("SELECT * FROM tycoon.progression_application WHERE request_id=%s",(source,)).fetchall()
    after=read(conn,package,actor,tick)
    before=(after[0].copy(),after[1].copy(),after[2].copy())
    if data["item"]=="attribute":
        key=data["attribute_id"]
        before[0][key]=str(exact(after[0][key])-quantity)
        if credits or apps!=[dict(source_id=source,request_id=source,actor_id=actor,effect_id=STORE_EFFECT,tick=tick)] or attribute_change(package,before,key,quantity)!=after:
            raise StateError("store enhancement verification failed")
    elif apps or credits!=[credit_for(source,source,actor,data["item"],i) for i in range(quantity)]:
        raise StateError("store credit verification failed")
    if (digest(canonical(snapshot(package,before,tick)))!=receipt["before_digest"]
        or digest(canonical(snapshot(package,after,tick)))!=receipt["state_digest"]
        or conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(source,)).fetchone()):
        raise StateError("store snapshot verification failed")
