"""Record material GM-established world facts and explicit actor disclosure.

Truth and an actor's belief are distinct. A material change can trigger only
the affected tension, at most once per fictional tick. An existing directive
is never replaced by a fresh draw. Ordinary agenda clocks are not advanced.
"""
from dataclasses import dataclass
from uuid import UUID
from .persistence import Context,StateError
from .time_store import _payload
from .world import config,text,integer,relevant_beliefs,plan as plan_world,verify as verify_world


@dataclass(frozen=True)
class WorldDevelopment:
    context: Context
    tension_id: str
    fact: str
    visibility: str
    authority_ref: str
    fact_key: str | None = None
    belief: str | None = None
    grievance: int | None = None

    def payload(self):
        if self.visibility not in ("gm","player") or len(text(self.fact))>4000:
            raise StateError("invalid world fact")
        if (self.fact_key is None)!=(self.belief is None):
            raise StateError("explicit disclosure requires fact key and belief")
        if self.fact_key is not None:
            text(self.fact_key)
            if len(text(self.belief))>2000:
                raise StateError("belief too long")
        if self.grievance is not None:
            integer(self.grievance)
        return _payload(self,"world_development",tension_id=text(self.tension_id),
            fact=self.fact,visibility=self.visibility,fact_key=self.fact_key,
            belief=self.belief,grievance=self.grievance)


def context(conn,package,tension_id):
    cfg=config(package)
    row=conn.execute("SELECT * FROM tycoon.world_tension WHERE id=%s",(tension_id,)).fetchone()
    from .world import retired
    if not row or retired(conn,"tension",tension_id):
        raise StateError("unknown or retired world tension")
    profile=cfg["conflicts"].get(row["profile"])
    if not profile or row["actor_id"] not in cfg["actors"] or row["target_id"] not in cfg["actors"]:
        raise StateError("invalid world tension binding")
    return row,profile


def plan(conn,binding,request,package):
    row,profile=context(conn,package,request.tension_id)
    tick=binding["tick"]
    source=request.context.request_id
    before=relevant_beliefs(conn,row["actor_id"],profile)
    after=before.copy()
    if request.fact_key is not None:
        keys={k for o in profile["outcomes"].values() for k in o.get("requires",{})}
        if request.fact_key not in keys:
            raise StateError("disclosure not relevant to tension profile")
        after[request.fact_key]={"belief":request.belief,"provenance":str(source)}
    grievance=row["grievance"] if request.grievance is None else request.grievance
    material=(grievance!=row["grievance"] or
        {k:v["belief"] for k,v in before.items()}!={k:v["belief"] for k,v in after.items()})
    eligible=material and (row["last_check"] is None or row["last_check"]<tick)
    details={"kind":"world_development","tension_id":row["id"],"actor_id":row["actor_id"],
             "fact":request.fact,"visibility":request.visibility,
             "grievance_before":row["grievance"],"grievance_after":grievance,
             "belief_before":before.get(request.fact_key),"belief_after":after.get(request.fact_key),
             "material_change":material,"reactive_check":eligible,"last_check_before":row["last_check"]}
    world_apply=None
    if eligible:
        details["world"],world_apply=plan_world(conn,binding,source,[tick],package,
            reactive={"tension":{**row,"grievance":grievance},"beliefs":after})
    def apply():
        conn.execute("INSERT INTO tycoon.narrative_fact VALUES (%s,%s,%s,%s)",
                     (source,tick,request.fact,request.visibility))
        if request.fact_key is not None:
            conn.execute("""INSERT INTO tycoon.actor_belief(actor_id,fact_id,belief,provenance)
                VALUES (%s,%s,%s,%s) ON CONFLICT(actor_id,fact_id) DO UPDATE
                SET belief=excluded.belief,provenance=excluded.provenance""",
                (row["actor_id"],request.fact_key,request.belief,str(source)))
        if grievance!=row["grievance"]:
            conn.execute("UPDATE tycoon.world_tension SET grievance=%s WHERE id=%s",(grievance,row["id"]))
        if world_apply is not None:
            world_apply()
    return tick,True,details,apply


def verify(conn,binding,op,data,package):
    r=op["receipt"]
    row,profile=context(conn,package,data["tension_id"])
    fact=conn.execute("SELECT * FROM tycoon.narrative_fact WHERE fact_id=%s",(op["request_id"],)).fetchone()
    if (not fact or fact["tick"]!=binding["tick"] or fact["fact"]!=data["fact"]
        or fact["visibility"]!=data["visibility"] or r["fact"]!=data["fact"]
        or r["visibility"]!=data["visibility"] or r["tension_id"]!=row["id"]
        or r["actor_id"]!=row["actor_id"] or row["grievance"]!=r["grievance_after"]
        or row["grievance"]!=(data["grievance"] if data["grievance"] is not None else r["grievance_before"])):
        raise StateError("world development verification failed")
    if data["fact_key"] is not None:
        belief=relevant_beliefs(conn,row["actor_id"],profile).get(data["fact_key"])
        if belief!={"belief":data["belief"],"provenance":str(op["request_id"])} or belief!=r["belief_after"]:
            raise StateError("world disclosure verification failed")
    elif r["belief_before"] is not None or r["belief_after"] is not None:
        raise StateError("unexpected world disclosure")
    old,new=r["belief_before"],r["belief_after"]
    material=(r["grievance_before"]!=r["grievance_after"] or
              (old or {}).get("belief")!=(new or {}).get("belief"))
    prior=conn.execute("""SELECT max(tick) AS tick FROM tycoon.world_check
        WHERE tension_id=%s AND request_id<>%s""",(row["id"],op["request_id"])).fetchone()["tick"]
    if prior!=r["last_check_before"]:
        raise StateError("world development cursor verification failed")
    eligible=material and (prior is None or prior<binding["tick"])
    if r["material_change"]!=material or r["reactive_check"]!=eligible:
        raise StateError("world reactive eligibility verification failed")
    if eligible:
        verify_world(conn,binding,op,[binding["tick"]],package,reactive_id=row["id"])
    elif ("world" in r or row["last_check"]!=prior or
          conn.execute("SELECT 1 FROM tycoon.world_check WHERE request_id=%s",(op["request_id"],)).fetchone() or
          conn.execute("SELECT 1 FROM tycoon.rng_draw WHERE request_id=%s",(op["request_id"],)).fetchone()):
        raise StateError("unexpected reactive world check")
