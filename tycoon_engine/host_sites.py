"""First-encounter site claims from explicit GM attestation and verified facts.

The scene corroborates presence, not travel or intrinsic significance. The
GM supplies those judgments using actual world facts and a canonical site ID.
No undiscovered site catalog, automatic movement or reward selection exists.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5
from .persistence import Context,StateError,canonical,_payload
from .host import config,require_active,view as host_view
from .host_choices import credit_for,insert_credit
from .host_draw import ClaimCredit,plan as plan_draw,verify as verify_draw
from .scene import opening_anchor

CLASSES={"meaningful":"premium","epochal":"supreme"}


def label(v,limit=200):
    if not isinstance(v,str) or not v.strip() or len(v)>limit or v!=v.strip():
        raise StateError("invalid site encounter terms")
    return v


def require_host(conn,package,actor):
    if config(package) is None:
        raise StateError("site sign-in unavailable")
    require_active(conn,package,actor)


def plain(row):
    return {k:str(v) if isinstance(v,UUID) else v for k,v in row.items()}


def known_site(row):
    return {k:row[k] for k in ("site_id","name","discovered_tick")}


def available(conn,actor,limit=10,offset=0):
    rows=conn.execute("""SELECT s.* FROM tycoon.system_site_encounter s
        JOIN tycoon.operation o ON o.request_id=s.discovered_request
        WHERE s.actor_id=%s AND o.verified AND NOT EXISTS (
            SELECT 1 FROM tycoon.system_site_claim c WHERE c.actor_id=s.actor_id AND c.site_id=s.site_id)
        ORDER BY s.discovered_tick,s.site_id LIMIT %s OFFSET %s""",(actor,limit+1,offset)).fetchall()
    return {"sites":[known_site(r) for r in rows[:limit]],"truncated":len(rows)>limit}


@dataclass(frozen=True)
class DiscoverSite:
    context: Context
    actor_id: str
    site_id: str
    name: str
    location_id: str
    significance: str
    significance_basis: str
    evidence_id: UUID
    authority_ref: str

    def payload(self):
        if self.significance not in CLASSES or not isinstance(self.evidence_id,UUID):
            raise StateError("invalid site encounter classification")
        return _payload(self,"discover_host_site",actor_id=label(self.actor_id),
            site_id=label(self.site_id),name=label(self.name),location_id=label(self.location_id),
            significance=self.significance,significance_basis=label(self.significance_basis,4000),
            evidence_id=str(self.evidence_id))


def encounter_terms(conn,binding,package,data,rid,revision):
    actor=data["actor_id"]
    require_host(conn,package,actor)
    tick=binding["tick"]
    eid=UUID(data["evidence_id"])
    fact=conn.execute("""SELECT f.tick,f.visibility,o.generation,o.result_revision,o.verified
        FROM tycoon.narrative_fact f JOIN tycoon.operation o ON o.request_id=f.fact_id
        WHERE f.fact_id=%s""",(eid,)).fetchone()
    if (not fact or not fact["verified"] or fact["generation"]!=binding["generation"]
        or fact["result_revision"]>revision or fact["tick"]!=tick or fact["visibility"]!="player"):
        raise StateError("site discovery requires verified current encounter evidence")
    anchor=conn.execute("SELECT location,participants FROM tycoon.scene_anchor").fetchone() or opening_anchor(package)
    if not anchor or anchor["location"]!=data["location_id"] or actor not in anchor["participants"]:
        raise StateError("site discovery requires corroborated current presence")
    return dict(actor_id=actor,site_id=data["site_id"],name=data["name"],location_id=data["location_id"],
        significance=data["significance"],significance_basis=data["significance_basis"],
        evidence_id=eid,discovered_request=rid,discovered_tick=tick)


def plan_discover(conn,binding,request,package):
    import json
    row=encounter_terms(conn,binding,package,json.loads(request.payload()),request.context.request_id,request.context.revision)
    if conn.execute("""SELECT 1 FROM tycoon.system_site_encounter
        WHERE (actor_id=%s AND site_id=%s) OR evidence_id=%s""",
        (row["actor_id"],row["site_id"],row["evidence_id"])).fetchone():
        raise StateError("site or encounter evidence already registered")
    def apply():
        conn.execute("""INSERT INTO tycoon.system_site_encounter
            (actor_id,site_id,name,location_id,significance,significance_basis,evidence_id,discovered_request,discovered_tick)
            VALUES (%(actor_id)s,%(site_id)s,%(name)s,%(location_id)s,%(significance)s,%(significance_basis)s,
                    %(evidence_id)s,%(discovered_request)s,%(discovered_tick)s)""",row)
    return binding["tick"],True,{"kind":"host_site_discovery","site":known_site(row)},apply


def verify_discover(conn,binding,op,data,package):
    row=encounter_terms(conn,binding,package,data,op["request_id"],op["base_revision"])
    actual=conn.execute("SELECT * FROM tycoon.system_site_encounter WHERE discovered_request=%s",
                        (op["request_id"],)).fetchone()
    if row!=actual or op["receipt"]["site"]!=known_site(row):
        raise StateError("site discovery verification failed")
    from .host_offers import verify_no_reward
    verify_no_reward(conn,op["request_id"])


@dataclass(frozen=True)
class ClaimSite:
    context: Context
    actor_id: str
    site_id: str
    retain: bool
    authority_ref: str

    def payload(self):
        if type(self.retain) is not bool:
            raise StateError("invalid site claim")
        return _payload(self,"claim_host_site",actor_id=label(self.actor_id),
                        site_id=label(self.site_id),retain=self.retain)


def claim_terms(conn,binding,package,data,rid):
    actor=data["actor_id"]
    require_host(conn,package,actor)
    site=conn.execute("""SELECT s.* FROM tycoon.system_site_encounter s
        JOIN tycoon.operation o ON o.request_id=s.discovered_request
        WHERE s.actor_id=%s AND s.site_id=%s AND o.verified""",(actor,data["site_id"])).fetchone()
    if not site or site["discovered_tick"]>binding["tick"]:
        raise StateError("no verified discovered site")
    source=uuid5(binding["campaign_id"],canonical(["site_sign_in",actor,site["site_id"]]))
    credit=credit_for(source,rid,actor,CLASSES[site["significance"]])
    row=dict(actor_id=actor,site_id=site["site_id"],request_id=rid,tick=binding["tick"],
             credit_id=credit["id"],retained=data["retain"])
    return site,row,credit


def claim_public(site,row,credit):
    return {**known_site(site),"claimed_tick":row["tick"],"credit_id":str(credit["id"]),
            "credit_class":credit["credit_class"],"retained":row["retained"]}


def plan_claim(conn,binding,request,package):
    import json
    site,row,credit=claim_terms(conn,binding,package,json.loads(request.payload()),request.context.request_id)
    if conn.execute("SELECT 1 FROM tycoon.system_site_claim WHERE actor_id=%s AND site_id=%s",
                    (request.actor_id,request.site_id)).fetchone():
        raise StateError("site already claimed")
    if request.retain:
        h=host_view(conn,package,request.actor_id)
        h["credits"][credit["credit_class"]]+=1
        details={"host":h}
        draw_apply=None
    else:
        draw=ClaimCredit(request.context,request.actor_id,credit["credit_class"],request.authority_ref)
        _,_,details,draw_apply=plan_draw(conn,binding,draw,package,issued_credit=credit)
    details.update(kind="host_site_claim",site_claim=claim_public(site,row,credit))
    def apply():
        insert_credit(conn,credit)
        conn.execute("""INSERT INTO tycoon.system_site_claim(actor_id,site_id,request_id,tick,credit_id,retained)
            VALUES (%(actor_id)s,%(site_id)s,%(request_id)s,%(tick)s,%(credit_id)s,%(retained)s)""",row)
        if draw_apply:
            draw_apply()
    return binding["tick"],True,details,apply


def verify_claim(conn,binding,op,data,package):
    site,row,credit=claim_terms(conn,binding,package,data,op["request_id"])
    actual=conn.execute("SELECT * FROM tycoon.system_site_claim WHERE request_id=%s",(op["request_id"],)).fetchone()
    issued=conn.execute("SELECT * FROM tycoon.system_draw_credit WHERE id=%s",(credit["id"],)).fetchone()
    receipt=op["receipt"]
    if (row!=actual or issued!={**credit,"status":"available" if data["retain"] else "consumed"}
        or receipt["site_claim"]!=claim_public(site,row,credit) or receipt["host"]!=host_view(conn,package,data["actor_id"])):
        raise StateError("site claim verification failed")
    if data["retain"]:
        for table in ("rng_draw","settlement","progression_application"):
            if conn.execute("SELECT 1 FROM tycoon."+table+" WHERE request_id=%s",(op["request_id"],)).fetchone():
                raise StateError("retained site claim applied premature effect")
        if "award" in receipt:
            raise StateError("retained site claim drew award")
    else:
        if receipt.get("award",{}).get("credit_id")!=str(credit["id"]):
            raise StateError("site claim selected incorrect credit")
        verify_draw(conn,binding,op,{**data,"credit_class":credit["credit_class"]},package)
