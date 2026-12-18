"""Commit one actual specification for a selected award, without rerolling.

Currency and existing mastery floors settle through authoritative services.
Other exact entitlements are recorded, but never presented as usable until
their actual adapter exists. No live catalog or award generation in this file.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5
from collections.abc import Mapping
from psycopg.types.json import Jsonb
from .persistence import Context,StateError,canonical,digest,_payload
from .host import require_active,config as host_config,host_accounts
from .progression import definitions,exact,read,snapshot,persist_transition,apply_changes,validate_changes
from . import host_cash as cash

EFFECT="@host_mastery_grant"
CHARACTER_EFFECT="@host_character_grant"
CHARACTER_CATEGORIES={"cultivation_physique","intrinsic_ability","general_talent","inherent_resilience",
                      "knowledge","spiritual_knowledge","cultivation_method","martial_technique",
                      "martial_inheritance","skill_mastery"}


def label(value):
    if not isinstance(value,str) or not value.strip() or len(value)>4000:
        raise StateError("invalid specification text")
    return value


def quantity(value):
    if not isinstance(value,str) or not value.isascii() or not value.isdecimal():
        raise StateError("exact positive integer quantity required")
    n=int(value)
    if n<=0 or str(n)!=value:
        raise StateError("invalid award quantity")
    return n


def validate_spec(spec,award):
    fields={"name","category","rarity","quantity","unit","scope","intrinsic_significance",
            "conditions","duration","ownership","compatibility","activation","access","effect"}
    if not isinstance(spec,Mapping) or set(spec)!=fields:
        raise StateError("incomplete award specification")
    for k in fields-{"effect","quantity"}:
        label(spec[k])
    quantity(spec["quantity"])
    if spec["category"]!=award["category"] or spec["rarity"]!=award["rarity"]:
        raise StateError("specification conflicts with committed classification")
    e=spec["effect"]
    if not isinstance(e,Mapping):
        raise StateError("typed award effect required")
    kind=e.get("kind")
    if kind=="currency":
        if (award["category"] not in ("currency","spiritual_currency")
            or set(e)!={"kind","currency","amount_minor"} or spec["unit"]!=e["currency"]
            or quantity(e["amount_minor"])!=quantity(spec["quantity"])):
            raise StateError("currency effect conflicts with committed award")
        label(e["currency"])
    elif kind=="mastery_floor":
        if (award["category"]!="skill_mastery" or set(e)!={"kind","definition_id","points"}
            or spec["quantity"]!="1"):
            raise StateError("mastery effect conflicts with committed award")
        label(e["definition_id"])
        if exact(e["points"])<=0 or str(exact(e["points"]))!=e["points"]:
            raise StateError("invalid mastery floor")
    elif kind=="character_effect":
        if (award["category"] not in CHARACTER_CATEGORIES or set(e)!={"kind","changes"}
            or spec["quantity"]!="1" or spec["ownership"]!="host" or spec["activation"] not in ("automatic","consent","manual")
            or not isinstance(e["changes"],list) or not e["changes"]):
            raise StateError("invalid direct character award")
        for change in e["changes"]:
            if not isinstance(change,Mapping) or change.get("action") not in ("delta","floor","modifier","grant"):
                raise StateError("invalid direct character change")
            if change["action"]!="grant" and exact(change.get("amount"))<=0:
                raise StateError("direct enhancement must be positive")
            if award["category"]=="skill_mastery" and change["action"]!="floor":
                raise StateError("direct mastery requires a floor")
    elif kind=="physical_lot":
        from .host_custody import PHYSICAL_CATEGORIES
        if (award["category"] not in PHYSICAL_CATEGORIES or not {"kind","condition","nonliving"}<=set(e) or set(e)-{"kind","condition","nonliving","conversion"}
            or e["nonliving"] is not True or spec["ownership"]!="host"
            or spec["activation"]!="manual" or spec["access"]!="system_custody"):
            raise StateError("physical lot requires owned nonliving goods and deliberate retrieval")
        label(e["condition"])
        if "conversion" in e:
            c=e["conversion"]
            if (award["category"] not in ("cultivation_resource","spiritual_medicine")
                or not isinstance(c,Mapping) or set(c)!={"definition_id","units_per_item"}
                or exact(c["units_per_item"])<=0 or str(exact(c["units_per_item"]))!=c["units_per_item"]):
                raise StateError("invalid cultivation resource conversion terms")
            label(c["definition_id"])
    elif kind=="asset_title":
        if (set(e)!={"kind","asset_category"} or spec["quantity"]!="1"
            or spec["ownership"]!="host" or spec["activation"]!="automatic"
            or award["category"] in ("currency","spiritual_currency","skill_mastery")):
            raise StateError("invalid title award")
        label(e["asset_category"])
    elif kind=="factual_entitlement":
        if (set(e)!={"kind","entitlement_type","terms"}
            or e["entitlement_type"] not in ("knowledge","service","access","capability")
            or spec["ownership"]!="host"):
            raise StateError("invalid factual entitlement")
        label(e["terms"])
        if award["category"] in ("currency","spiritual_currency","skill_mastery"):
            raise StateError("factual entitlement cannot replace quantitative award")
    elif kind=="pending_domain":
        if set(e)!={"kind","domain","definition","magnitude","requirements"}:
            raise StateError("incomplete domain effect")
        for k in set(e)-{"kind"}:
            label(e[k])
    else:
        raise StateError("unknown award effect")
    if kind in ("currency","mastery_floor") and spec["activation"]!="automatic":
        raise StateError("automatic adapter cannot apply consent-dependent award")
    return dict(spec)


@dataclass(frozen=True)
class SpecifyHostAward:
    context: Context
    actor_id: str
    credit_id: UUID
    specification: dict
    authority_ref: str

    def payload(self):
        if not isinstance(self.credit_id,UUID) or not isinstance(self.specification,dict):
            raise StateError("invalid award specification identity")
        return _payload(self,"specify_host_award",actor_id=label(self.actor_id),
                        credit_id=str(self.credit_id),specification=self.specification)


def selected(conn,actor,cid):
    row=conn.execute("""SELECT a.* FROM tycoon.system_award a
        JOIN tycoon.system_draw_credit c ON c.id=a.credit_id
        JOIN tycoon.operation o ON o.request_id=a.selected_request
        WHERE a.credit_id=%s AND c.actor_id=%s AND c.status='consumed' AND o.verified""",
        (cid,actor)).fetchone()
    if not row or row["status"]!="pending_specification":
        raise StateError("no eligible committed award")
    return row


def public(record):
    return {k:str(v) if isinstance(v,UUID) else v for k,v in record.items()}


def inventory(conn,actor,limit=10,offset=0):
    rows=conn.execute("""SELECT credit_id,tick,specification,delivery_status,delivery
        FROM tycoon.system_award_specification WHERE actor_id=%s
        ORDER BY tick,credit_id LIMIT %s OFFSET %s""",(actor,limit+1,offset)).fetchall()
    for row in rows[:limit]:
        completed=conn.execute("""SELECT receipt->'award_completion' AS completion FROM tycoon.operation
            WHERE verified AND receipt->>'kind'='complete_host_award'
            AND receipt->'award_completion'->>'credit_id'=%s""",(str(row["credit_id"]),)).fetchone()
        if completed:
            row["delivery_status"]="delivered"
            row["delivery"]=completed["completion"]["delivery"]
    from .host_custody import list_lots
    return {"awards":[public(r) for r in rows[:limit]],"truncated":len(rows)>limit,
            **list_lots(conn,actor,limit,offset)}


def award_currency_config(conn,package,actor,currency):
    from .economy import currencies
    c=host_config(package)
    if currency==c["currency"]:
        return c
    if currency not in currencies(package):
        return None
    accounts=conn.execute("""SELECT id,kind,owner_id,control_id FROM tycoon.account
        WHERE currency=%s AND (kind='issuance' OR (kind='ordinary' AND owner_id=%s AND control_id=%s))
        ORDER BY id""",(currency,actor,actor)).fetchall()
    issuers=[a["id"] for a in accounts if a["kind"]=="issuance"]
    recipients=[a["id"] for a in accounts if a["kind"]=="ordinary"]
    if len(issuers)!=1 or len(recipients)!=1:
        return None
    return {**c,"currency":currency,"issuer":issuers[0],"account":recipients[0]}


def resolve_kind(package,spec,*,activate=False,conn=None,actor=None):
    e=spec["effect"]
    if e["kind"]=="currency" and (e["currency"]==host_config(package)["currency"] or
            (conn is not None and award_currency_config(conn,package,actor,e["currency"]) is not None)):
        return "currency"
    if e["kind"]=="mastery_floor" and definitions(package)[0].get(e["definition_id"],{}).get("kind")=="skill":
        return "mastery_floor"
    if e["kind"]=="character_effect":
        defs,_=definitions(package)
        if any(c.get("definition") not in defs for c in e["changes"]):
            return "pending_domain"
        validate_changes(defs,e["changes"])
        if spec["category"]=="skill_mastery" and any(defs[c["definition"]]["kind"]!="skill" for c in e["changes"]):
            raise StateError("mastery floor requires a skill")
        return "character_effect" if activate or spec["activation"]=="automatic" else "pending_domain"
    if e["kind"]=="physical_lot":
        return "physical_lot"
    if e["kind"]=="factual_entitlement":
        return "factual_entitlement"
    if e["kind"]=="asset_title":
        return "asset_title"
    return "pending_domain"


def asset_title(actor,cid,spec):
    return dict(id="award."+str(uuid5(cid,"asset_title")),owner_id=actor,
                name=spec["name"],category=spec["effect"]["asset_category"],
                valuation_currency=None,valuation_minor=None,valuation_tick=None,valuation_source=None)


def mastery(package,before,e):
    after,_=apply_changes(package,before,[dict(definition=e["definition_id"],action="floor",amount=e["points"])],
                         "mastery_floor",0)
    return after


def character_receipt(package,before,after,changes,tick):
    keys=sorted({c["definition"] for c in changes if c["action"] in ("delta","floor")})
    slots=sorted({(c["definition"],c["slot"]) for c in changes if c["action"]=="modifier"})
    grants=sorted({c["definition"] for c in changes if c["action"]=="grant"})
    return dict(kind="character_effect",
                prior_values={k:before[0][k] for k in keys},
                prior_modifiers=[dict(definition_id=k,slot=s,prior=before[1].get((k,s))) for k,s in slots],
                prior_grants={k:before[2].get(k) for k in grants},
                before_digest=digest(canonical(snapshot(package,before,tick))),
                state_digest=digest(canonical(snapshot(package,after,tick))))


def reconstruct_before(after,receipt):
    before=tuple(d.copy() for d in after)
    before[0].update(receipt["prior_values"])
    for m in receipt["prior_modifiers"]:
        k=(m["definition_id"],m["slot"])
        if m["prior"] is None:
            before[1].pop(k,None)
        else:
            before[1][k]=m["prior"]
    for k,prior in receipt["prior_grants"].items():
        if prior is None:
            before[2].pop(k,None)
        else:
            before[2][k]=prior
    return before


def mastery_receipt(package,before,after,tick,key):
    return dict(kind="mastery_floor",definition_id=key,before=before[0][key],after=after[0][key],
                before_digest=digest(canonical(snapshot(package,before,tick))),
                state_digest=digest(canonical(snapshot(package,after,tick))))


def plan(conn,binding,request,package):
    actor,cid=request.actor_id,request.credit_id
    require_active(conn,package,actor)
    award=selected(conn,actor,cid)
    if conn.execute("SELECT 1 FROM tycoon.system_award_specification WHERE credit_id=%s",(cid,)).fetchone():
        raise StateError("award already specified")
    spec=validate_spec(request.specification,award)
    kind=resolve_kind(package,spec,conn=conn,actor=actor)
    tick=binding["tick"]
    source=uuid5(cid,"specification_delivery")
    rid=request.context.request_id
    e=spec["effect"]
    deliver=lambda:None
    if kind=="currency":
        c=award_currency_config(conn,package,actor,e["currency"])
        balances={k:int(r["balance"]) for k,r in host_accounts(conn,c).items()}
        event,settlement=cash.event(binding,c,source,rid,tick,"award",quantity(e["amount_minor"]),
                                   cash.debt(conn,actor,c["currency"]))
        delivery={"kind":kind,"cash":cash.plain(event)}
        deliver=lambda:cash.apply(conn,event,settlement,balances)
    elif kind=="mastery_floor":
        before=read(conn,package,actor,tick)
        after=mastery(package,before,e)
        delivery=mastery_receipt(package,before,after,tick,e["definition_id"])
        deliver=lambda:persist_transition(conn,rid,actor,EFFECT,source,tick,before,after)
    elif kind=="character_effect":
        before=read(conn,package,actor,tick)
        after,_=apply_changes(package,before,e["changes"],source,tick)
        delivery=character_receipt(package,before,after,e["changes"],tick)
        deliver=lambda:persist_transition(conn,rid,actor,CHARACTER_EFFECT,source,tick,before,after)
    elif kind=="physical_lot":
        from .host_custody import title_and_lot,award_receipt,deliver as deliver_lot
        title,lot=title_and_lot(actor,cid,rid,spec)
        delivery=award_receipt(title,lot)
        deliver=lambda:deliver_lot(conn,title,lot)
    elif kind=="asset_title":
        title=asset_title(actor,cid,spec)
        delivery={"kind":kind,"asset":title}
        def deliver():
            conn.execute("""INSERT INTO tycoon.asset(id,owner_id,name,category)
                VALUES (%(id)s,%(owner_id)s,%(name)s,%(category)s)""",title)
    elif kind=="factual_entitlement":
        delivery={"kind":kind,"entitlement_type":e["entitlement_type"],"terms":e["terms"],
                  "exercise_status":"not_exercised"}
    else:
        delivery={"kind":"pending_domain","reason":"required_domain_adapter_unavailable"}
    row=dict(credit_id=cid,request_id=rid,actor_id=actor,tick=tick,specification=spec,
             specification_digest=digest(canonical(spec)),
             delivery_status="pending_adapter" if kind=="pending_domain" else "delivered",delivery=delivery)
    def apply():
        conn.execute("""INSERT INTO tycoon.system_award_specification
            (credit_id,request_id,actor_id,tick,specification,specification_digest,delivery_status,delivery)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s)""",
            (cid,rid,actor,tick,Jsonb(spec),row["specification_digest"],row["delivery_status"],Jsonb(delivery)))
        deliver()
    return tick,True,{"kind":"host_award_specification","award_specification":public(row)},apply


def verify(conn,binding,op,data,package):
    actor,cid=data["actor_id"],UUID(data["credit_id"])
    require_active(conn,package,actor)
    spec=validate_spec(data["specification"],selected(conn,actor,cid))
    kind=resolve_kind(package,spec,conn=conn,actor=actor)
    tick=binding["tick"]
    source=uuid5(cid,"specification_delivery")
    rid=op["request_id"]
    row=conn.execute("SELECT * FROM tycoon.system_award_specification WHERE credit_id=%s",(cid,)).fetchone()
    if (not row or row["request_id"]!=rid or row["actor_id"]!=actor or row["tick"]!=tick
        or row["specification"]!=spec or row["specification_digest"]!=digest(canonical(spec))
        or row["delivery_status"]!=("pending_adapter" if kind=="pending_domain" else "delivered")
        or public(row)!=op["receipt"]["award_specification"]):
        raise StateError("award specification verification failed")
    if conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(rid,)).fetchone():
        raise StateError("specification cannot reroll award")
    apps=conn.execute("SELECT * FROM tycoon.progression_application WHERE request_id=%s",(rid,)).fetchall()
    cash_rows=conn.execute("SELECT * FROM tycoon.system_cash_event WHERE request_id=%s",(rid,)).fetchall()
    e=spec["effect"]
    if kind=="currency":
        c=award_currency_config(conn,package,actor,e["currency"])
        event,settlement=cash.event(binding,c,source,rid,tick,"award",quantity(e["amount_minor"]),
                                   cash.debt(conn,actor,c["currency"],exclude_request=rid))
        if apps or cash_rows!=[event] or row["delivery"]!={"kind":kind,"cash":cash.plain(event)}:
            raise StateError("currency award verification failed")
        cash.verify(conn,event,settlement)
        for k,a in host_accounts(conn,c).items():
            total=conn.execute("SELECT COALESCE(sum(delta),0) AS n FROM tycoon.posting WHERE account_id=%s",(k,)).fetchone()["n"]
            if a["balance"]!=total:
                raise StateError("currency award balance verification failed")
    elif kind=="mastery_floor":
        d=row["delivery"]
        key=e["definition_id"]
        after=read(conn,package,actor,tick)
        before=tuple(v.copy() for v in after)
        before[0][key]=d["before"]
        if (cash_rows or apps!=[dict(source_id=source,request_id=rid,actor_id=actor,effect_id=EFFECT,tick=tick)]
            or d!=mastery_receipt(package,before,after,tick,key) or mastery(package,before,e)!=after):
            raise StateError("mastery award verification failed")
    elif kind=="character_effect":
        after=read(conn,package,actor,tick)
        before=reconstruct_before(after,row["delivery"])
        expected,_=apply_changes(package,before,e["changes"],source,tick)
        if (cash_rows or apps!=[dict(source_id=source,request_id=rid,actor_id=actor,effect_id=CHARACTER_EFFECT,tick=tick)]
            or expected!=after or row["delivery"]!=character_receipt(package,before,after,e["changes"],tick)
            or conn.execute("SELECT 1 FROM tycoon.system_earned_xp WHERE request_id=%s",(rid,)).fetchone()):
            raise StateError("direct character award verification failed")
    elif kind=="physical_lot":
        from .host_custody import title_and_lot,award_receipt,verify_award
        title,lot=title_and_lot(actor,cid,rid,spec)
        if apps or cash_rows or row["delivery"]!=award_receipt(title,lot):
            raise StateError("physical award delivery verification failed")
        verify_award(conn,title,lot)
    elif kind=="asset_title":
        title=asset_title(actor,cid,spec)
        actual=conn.execute("SELECT * FROM tycoon.asset WHERE id=%s",(title["id"],)).fetchone()
        if apps or cash_rows or actual!=title or row["delivery"]!={"kind":kind,"asset":title}:
            raise StateError("asset title award verification failed")
    elif kind=="factual_entitlement":
        if apps or cash_rows or row["delivery"]!={"kind":kind,"entitlement_type":e["entitlement_type"],
                "terms":e["terms"],"exercise_status":"not_exercised"}:
            raise StateError("factual entitlement verification failed")
    elif apps or cash_rows or row["delivery"]!={"kind":"pending_domain","reason":"required_domain_adapter_unavailable"}:
        raise StateError("unsupported award applied prematurely")


@dataclass(frozen=True)
class CompleteHostAward:
    context: Context
    actor_id: str
    credit_id: UUID
    authority_ref: str
    consent_ref: str | None = None

    def payload(self):
        if not isinstance(self.credit_id,UUID):
            raise StateError("invalid award identity")
        return _payload(self,"complete_host_award",actor_id=label(self.actor_id),credit_id=str(self.credit_id),
                        consent_ref=label(self.consent_ref) if self.consent_ref is not None else None)


def completion_terms(conn,package,actor,cid,consent_ref=None):
    require_active(conn,package,actor)
    row=conn.execute("""SELECT s.* FROM tycoon.system_award_specification s
        JOIN tycoon.operation o ON o.request_id=s.request_id
        WHERE s.credit_id=%s AND s.actor_id=%s AND o.verified""",(cid,actor)).fetchone()
    if not row or row["delivery_status"]!="pending_adapter":
        raise StateError("no pending award")
    if conn.execute("""SELECT 1 FROM tycoon.operation WHERE verified
        AND receipt->>'kind'='complete_host_award'
        AND receipt->'award_completion'->>'credit_id'=%s""",(str(cid),)).fetchone():
        raise StateError("award already completed")
    spec=validate_spec(row["specification"],selected(conn,actor,cid))
    if row["specification_digest"]!=digest(canonical(spec)):
        raise StateError("original award specification mismatch")
    if spec["activation"]!="automatic" and not consent_ref:
        raise StateError("explicit activation or consent evidence required")
    if resolve_kind(package,spec,activate=True,conn=conn,actor=actor) not in ("character_effect","mastery_floor","currency"):
        raise StateError("original effect adapter not available")
    return row,spec


def plan_completion(conn,binding,request,package):
    actor,cid=request.actor_id,request.credit_id
    row,spec=completion_terms(conn,package,actor,cid,request.consent_ref)
    tick=binding["tick"]
    rid=request.context.request_id
    source=uuid5(cid,"specification_delivery")
    e=spec["effect"]
    if e["kind"]=="currency":
        c=award_currency_config(conn,package,actor,e["currency"])
        balances={k:int(r["balance"]) for k,r in host_accounts(conn,c).items()}
        event,settlement=cash.event(binding,c,source,rid,tick,"award",quantity(e["amount_minor"]),
                                   cash.debt(conn,actor,c["currency"]))
        result=dict(credit_id=str(cid),actor_id=actor,specification_digest=row["specification_digest"],
                    delivery_status="delivered",delivery={"kind":"currency","cash":cash.plain(event)})
        return tick,True,{"kind":"complete_host_award","award_completion":result},lambda:cash.apply(conn,event,settlement,balances)
    before=read(conn,package,actor,tick)
    if e["kind"]=="mastery_floor":
        after=mastery(package,before,e)
        delivery=mastery_receipt(package,before,after,tick,e["definition_id"])
        effect_id=EFFECT
    else:
        changes=e["changes"]
        after,_=apply_changes(package,before,changes,source,tick)
        delivery=character_receipt(package,before,after,changes,tick)
        effect_id=CHARACTER_EFFECT
    result=dict(credit_id=str(cid),actor_id=actor,specification_digest=row["specification_digest"],
                delivery_status="delivered",delivery=delivery)
    def apply():
        persist_transition(conn,rid,actor,effect_id,source,tick,before,after)
    return tick,True,{"kind":"complete_host_award","award_completion":result},apply


def verify_completion(conn,binding,op,data,package):
    actor,cid=data["actor_id"],UUID(data["credit_id"])
    row,spec=completion_terms(conn,package,actor,cid,data.get("consent_ref"))
    tick=binding["tick"]
    rid=op["request_id"]
    source=uuid5(cid,"specification_delivery")
    result=op["receipt"]["award_completion"]
    e=spec["effect"]
    if e["kind"]=="currency":
        c=award_currency_config(conn,package,actor,e["currency"])
        event,settlement=cash.event(binding,c,source,rid,tick,"award",quantity(e["amount_minor"]),
                                   cash.debt(conn,actor,c["currency"],exclude_request=rid))
        expected=dict(credit_id=str(cid),actor_id=actor,specification_digest=row["specification_digest"],
                      delivery_status="delivered",delivery={"kind":"currency","cash":cash.plain(event)})
        rows=conn.execute("SELECT * FROM tycoon.system_cash_event WHERE request_id=%s",(rid,)).fetchall()
        if (result!=expected or rows!=[event]
            or conn.execute("SELECT 1 FROM tycoon.progression_application WHERE request_id=%s",(rid,)).fetchone()
            or conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(rid,)).fetchone()):
            raise StateError("currency award completion verification failed")
        cash.verify(conn,event,settlement)
        for k,a in host_accounts(conn,c).items():
            total=conn.execute("SELECT COALESCE(sum(delta),0) AS n FROM tycoon.posting WHERE account_id=%s",(k,)).fetchone()["n"]
            if a["balance"]!=total:
                raise StateError("currency award balance verification failed")
        return
    after=read(conn,package,actor,tick)
    if e["kind"]=="mastery_floor":
        key=e["definition_id"]
        before=tuple(v.copy() for v in after)
        before[0][key]=result["delivery"]["before"]
        expected=mastery(package,before,e)
        delivery=mastery_receipt(package,before,after,tick,key)
        effect_id=EFFECT
    else:
        before=reconstruct_before(after,result["delivery"])
        changes=e["changes"]
        expected,_=apply_changes(package,before,changes,source,tick)
        delivery=character_receipt(package,before,after,changes,tick)
        effect_id=CHARACTER_EFFECT
    apps=conn.execute("SELECT * FROM tycoon.progression_application WHERE request_id=%s",(rid,)).fetchall()
    if (expected!=after or apps!=[dict(source_id=source,request_id=rid,actor_id=actor,effect_id=effect_id,tick=tick)]
        or result!=dict(credit_id=str(cid),actor_id=actor,specification_digest=row["specification_digest"],
                        delivery_status="delivered",delivery=delivery)
        or conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(rid,)).fetchone()):
        raise StateError("award completion verification failed")
