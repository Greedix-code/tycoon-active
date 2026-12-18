"""Independent elapsed-day checks and immutable voluntary objective offers.

A successful check reserves contextual generation; it is not a completed
objective or a reward. Actual generation is GM-owned and source-linked.
Contextual mode stops at a positive check until the actual offer is
registered. A disposable batch fixture retains the older isolated check path.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5
from psycopg.types.json import Jsonb
from .persistence import Context,StateError,canonical,_payload
from .host import config as host_config,read as host_read,require_active
from .host_daily import day_index
from .rng import RandomPlan,verify_draws
from .progression import definitions,read,exact

KINDS=("mission","opportunity")
STREAMS={"system.offer."+k for k in KINDS}
RANKS=("minor","moderate","major","extraordinary","historic")
MISSION_REWARDS=(("standard",2),("standard",5),("premium",2),("premium",5),("supreme",2))
OPPORTUNITY_REWARDS=(("standard",1),("standard",1),("premium",1),("premium",1),("supreme",1))


def label(value,limit=200):
    if not isinstance(value,str) or not value.strip() or len(value)>limit:
        raise StateError("invalid objective text")
    return value


def check_id(binding,actor,day,kind):
    return uuid5(binding["campaign_id"],canonical(["host_daily_offer",actor,day,kind]))


def purpose(actor,day,kind):
    return canonical(["host_daily_offer",actor,day,kind])


def choices(kind):
    return [["no",70],["yes",30]] if kind=="mission" else [["no",90],["yes",10]]


def last_candidate(conn,actor,exclude=None):
    return conn.execute("""SELECT COALESCE(max(day_index),0) AS n FROM tycoon.system_offer_check
        WHERE actor_id=%s AND kind='mission' AND candidate AND (%s::uuid IS NULL OR request_id<>%s)""",
        (actor,exclude,exclude)).fetchone()["n"]


def contextual_mode(package):
    if host_config(package) is None:
        return False
    mode=package.configuration["system"].get("offer_boundary_mode","contextual")
    if mode=="contextual":
        return True
    if mode=="batch_fixture" and package.configuration["time"].get("development_only") is True:
        return False
    raise StateError("invalid contextual offer mode")


def last_issued(conn,actor,awakening_tick,at_tick):
    tick=conn.execute("""SELECT max(offered_tick) AS n FROM tycoon.system_offer
        WHERE actor_id=%s AND kind='mission' AND offered_tick<=%s""",(actor,at_tick)).fetchone()["n"]
    return day_index(awakening_tick,tick) if tick is not None else 0


def unresolved(conn,actor):
    return conn.execute("""SELECT c.id,c.tick,c.kind FROM tycoon.system_offer_check c
        WHERE c.actor_id=%s AND c.candidate
        AND NOT EXISTS (SELECT 1 FROM tycoon.system_offer f WHERE f.id=c.id)
        ORDER BY c.tick,c.kind,c.id""",(actor,)).fetchall()


class OfferBoundaryPlan:
    """Plan checks at actual elapsed-day boundaries before the next interval."""
    def __init__(self,conn,binding,package,request_id):
        self.conn,self.binding,self.package,self.rid=conn,binding,package,request_id
        self.actor=None
        self.rows=[]
        self.rng=None
        if contextual_mode(package):
            actor=host_config(package)["actor_id"]
            h=host_read(conn,package,actor)
            if h["status"]=="active":
                self.actor=actor
                self.at=h["awakening_tick"]
                self.last=last_issued(conn,actor,self.at,binding["tick"])
                self.waiting=unresolved(conn,actor)
                if any(r["tick"]!=binding["tick"] for r in self.waiting):
                    raise StateError("contextual offer boundary was skipped")

    def step(self,tick,due):
        if self.actor is None:
            return None
        if self.waiting:
            if any(r["tick"]!=tick for r in self.waiting):
                raise StateError("unresolved contextual offer")
            return str(self.waiting[0]["id"])
        if not due:
            return None
        if self.rng is None:
            self.rng=RandomPlan(self.conn,self.binding["campaign_id"],self.rid)
        rows=expected(self.binding,self.actor,self.at,self.rid,[tick],self.last,self.rng.draw)
        self.rows.extend(rows)
        self.waiting=[r for r in rows if r["candidate"]]
        return str(self.waiting[0]["id"]) if self.waiting else None

    def result(self,ticks):
        if not self.rows:
            if ticks:
                raise StateError("missing contextual day checks")
            return None,None
        if [r["tick"] for r in self.rows if r["kind"]=="mission"]!=list(ticks):
            raise StateError("contextual day checks do not match elapsed boundaries")
        rows=self.rows
        def apply():
            self.rng.apply()
            insert_checks(self.conn,rows)
        return [public(r) for r in rows],apply


def insert_checks(conn,rows):
    with conn.cursor() as cur:
        cur.executemany("""INSERT INTO tycoon.system_offer_check
            (id,actor_id,day_index,tick,kind,request_id,selected,forced,candidate)
            VALUES (%(id)s,%(actor_id)s,%(day_index)s,%(tick)s,%(kind)s,%(request_id)s,
                    %(selected)s,%(forced)s,%(candidate)s)""",rows)


def public(row):
    return {k:str(v) if isinstance(v,UUID) else v for k,v in row.items()}


def expected(binding,actor,at,request_id,ticks,last,draw):
    rows=[]
    for tick in ticks:
        day=day_index(at,tick)
        for kind in KINDS:
            identity=check_id(binding,actor,day,kind)
            yes=draw(identity,"system.offer."+kind,purpose(actor,day,kind),choices(kind))=="yes"
            forced=kind=="mission" and not yes and day-last>=7
            row=dict(id=identity,actor_id=actor,day_index=day,tick=tick,kind=kind,
                     request_id=request_id,selected=yes,forced=forced,candidate=yes or forced)
            rows.append(row)
            if kind=="mission" and row["candidate"]:
                last=day
    return rows


def plan_checks(conn,binding,package,request_id,ticks):
    if not ticks:
        return None,None
    c=host_config(package)
    if c is None:
        raise StateError("offer check requires configured host")
    actor=c["actor_id"]
    h=host_read(conn,package,actor)
    if h["status"]!="active":
        raise StateError("offer check requires awakened host")
    rng=RandomPlan(conn,binding["campaign_id"],request_id)
    rows=expected(binding,actor,h["awakening_tick"],request_id,ticks,last_candidate(conn,actor),rng.draw)
    def apply():
        rng.apply()
        insert_checks(conn,rows)
    return [public(r) for r in rows],apply


def verify_checks(conn,binding,op,package,ticks):
    c=host_config(package)
    if c is None:
        if ticks or "host_offer_checks" in op["receipt"]:
            raise StateError("unexpected host offer checks")
        return
    actual=conn.execute("""SELECT * FROM tycoon.system_offer_check WHERE request_id=%s
        ORDER BY day_index,kind""",(op["request_id"],)).fetchall()
    draws={k:v for k,v in verify_draws(conn,binding["campaign_id"],op["request_id"]).items() if v["stream"] in STREAMS}
    if not ticks:
        if actual or draws or "host_offer_checks" in op["receipt"]:
            raise StateError("unexpected offer check")
        return
    actor=c["actor_id"]
    h=host_read(conn,package,actor)
    used=set()
    def draw(identity,stream,purpose_value,weights):
        r=draws.get(identity)
        if not r or r["stream"]!=stream or r["purpose"]!=purpose_value or r["choices"]!=weights:
            raise StateError("offer draw context verification failed")
        used.add(identity)
        return r["selected"]
    if contextual_mode(package):
        from .persistence import operation_opening_tick
        opening=operation_opening_tick(conn,binding,op)
        last=last_issued(conn,actor,h["awakening_tick"],opening)
        rows=expected(binding,actor,h["awakening_tick"],op["request_id"],ticks,last,draw)
        if any(r["candidate"] and r["tick"]!=binding["tick"] for r in rows):
            raise StateError("contextual candidate passed without issuance")
    else:
        rows=expected(binding,actor,h["awakening_tick"],op["request_id"],ticks,
                      last_candidate(conn,actor,op["request_id"]),draw)
    if actual!=rows or used!=set(draws) or op["receipt"].get("host_offer_checks")!=[public(r) for r in rows]:
        raise StateError("offer check verification failed")


def candidates(conn,actor,limit=10,offset=0):
    rows=conn.execute("""SELECT c.* FROM tycoon.system_offer_check c
        JOIN tycoon.operation o ON o.request_id=c.request_id
        WHERE c.actor_id=%s AND c.candidate AND o.verified
        AND NOT EXISTS (SELECT 1 FROM tycoon.system_offer f WHERE f.id=c.id)
        ORDER BY c.day_index,c.kind LIMIT %s OFFSET %s""",(actor,limit+1,offset)).fetchall()
    return {"candidates":[public(r) for r in rows[:limit]],"truncated":len(rows)>limit}


def offers(conn,actor,limit=10,offset=0):
    rows=conn.execute("""SELECT * FROM tycoon.system_offer WHERE actor_id=%s
        ORDER BY offered_tick,id LIMIT %s OFFSET %s""",(actor,limit+1,offset)).fetchall()
    return {"offers":[public(r) for r in rows[:limit]],"truncated":len(rows)>limit}


@dataclass(frozen=True)
class RegisterOffer:
    context: Context
    actor_id: str
    candidate_id: UUID
    objective_key: str
    objective: str
    rank: str
    predicate: dict
    deadline_tick: int|None
    authority_ref: str

    def payload(self):
        if (not isinstance(self.candidate_id,UUID) or self.rank not in RANKS
            or not isinstance(self.predicate,dict)
            or (self.deadline_tick is not None and (type(self.deadline_tick) is not int or not 0<=self.deadline_tick<=2**63-1))):
            raise StateError("invalid objective terms")
        return _payload(self,"register_host_offer",actor_id=label(self.actor_id),candidate_id=str(self.candidate_id),
                        objective_key=label(self.objective_key),objective=label(self.objective,4000),rank=self.rank,
                        predicate=self.predicate,deadline_tick=self.deadline_tick)


def terms(conn,binding,package,data,rid):
    actor=data["actor_id"]
    require_active(conn,package,actor)
    source=conn.execute("""SELECT c.* FROM tycoon.system_offer_check c
        JOIN tycoon.operation o ON o.request_id=c.request_id
        WHERE c.id=%s AND c.actor_id=%s AND c.candidate AND o.verified""",
        (UUID(data["candidate_id"]),actor)).fetchone()
    if not source:
        raise StateError("no verified offer candidate")
    tick=binding["tick"]
    if contextual_mode(package) and tick!=source["tick"]:
        raise StateError("offer must be specified at its contextual boundary")
    deadline=data["deadline_tick"]
    if deadline is not None and deadline<=tick:
        raise StateError("objective deadline is not future")
    p=data["predicate"]
    # Initially only a future mastery rank crossing is supported as a typed
    # objective. Qualitative predicates require a separate evidence adapter.
    if set(p)!={"kind","definition_id","rank_id"} or p["kind"]!="skill_rank":
        raise StateError("unsupported objective predicate")
    d=definitions(package)[0].get(p["definition_id"])
    if not d or d["kind"]!="skill":
        raise StateError("objective requires a defined skill")
    threshold=next((exact(r["at"]) for r in d.get("ranks",()) if r["id"]==p["rank_id"]),None)
    if threshold is None or exact(read(conn,package,actor,tick)[0][p["definition_id"]])>=threshold:
        raise StateError("objective requires a future unachieved rank")
    klass,n=(MISSION_REWARDS if source["kind"]=="mission" else OPPORTUNITY_REWARDS)[RANKS.index(data["rank"])]
    return dict(id=source["id"],actor_id=actor,kind=source["kind"],objective_key=data["objective_key"],
                objective=data["objective"],rank=data["rank"],predicate=p,deadline_tick=deadline,
                offered_tick=tick,offered_request=rid,reward_class=klass,reward_quantity=n,
                status="offered",decided_request=None,completed_request=None,expired_request=None,expired_tick=None)


def offer_pending_guard(conn,binding,package,*,decision=False):
    pending=conn.execute("SELECT kind,tick FROM tycoon.time_pending").fetchone()
    if pending:
        if (not contextual_mode(package) or pending["kind"]!="host_offer"
            or pending["tick"]!=binding["tick"]):
            raise StateError("resolve pending requirement first")
        if decision and unresolved(conn,host_config(package)["actor_id"]):
            raise StateError("specify all contextual offers before decision")
    elif contextual_mode(package) and not decision:
        raise StateError("contextual offer registration requires its pending boundary")


def plan_register(conn,binding,request,package):
    import json
    offer_pending_guard(conn,binding,package)
    row=terms(conn,binding,package,json.loads(request.payload()),request.context.request_id)
    if conn.execute("""SELECT 1 FROM tycoon.system_offer WHERE id=%s OR
        (actor_id=%s AND kind=%s AND (objective_key=%s OR predicate=%s))""",
        (row["id"],row["actor_id"],row["kind"],row["objective_key"],Jsonb(row["predicate"]))).fetchone():
        raise StateError("objective already registered")
    def apply():
        conn.execute("""INSERT INTO tycoon.system_offer
            (id,actor_id,kind,objective_key,objective,rank,predicate,deadline_tick,offered_tick,
             offered_request,reward_class,reward_quantity,status,decided_request)
            VALUES (%(id)s,%(actor_id)s,%(kind)s,%(objective_key)s,%(objective)s,%(rank)s,%(predicate)s,
                    %(deadline_tick)s,%(offered_tick)s,%(offered_request)s,%(reward_class)s,
                    %(reward_quantity)s,%(status)s,%(decided_request)s)""",{**row,"predicate":Jsonb(row["predicate"])})
    return binding["tick"],True,{"kind":"host_offer_registration","host_offer":public(row)},apply


def verify_register(conn,binding,op,data,package):
    row=terms(conn,binding,package,data,op["request_id"])
    actual=conn.execute("SELECT * FROM tycoon.system_offer WHERE id=%s",(row["id"],)).fetchone()
    if actual!=row or op["receipt"]["host_offer"]!=public(row):
        raise StateError("objective registration verification failed")
    verify_no_reward(conn,op["request_id"])


def verify_no_reward(conn,rid):
    for table,column in (("system_draw_credit","source_request"),("rng_draw","request_id"),
                         ("settlement","request_id"),("progression_application","request_id")):
        if conn.execute("SELECT 1 FROM tycoon."+table+" WHERE "+column+"=%s",(rid,)).fetchone():
            raise StateError("offer registration or decision cannot issue benefit")


@dataclass(frozen=True)
class DecideOffer:
    context: Context
    actor_id: str
    offer_id: UUID
    decision: str
    authority_ref: str

    def payload(self):
        if not isinstance(self.offer_id,UUID) or self.decision not in ("accept","decline"):
            raise StateError("invalid objective decision")
        return _payload(self,"decide_host_offer",actor_id=label(self.actor_id),
                        offer_id=str(self.offer_id),decision=self.decision)


def plan_decide(conn,binding,request,package):
    offer_pending_guard(conn,binding,package,decision=True)
    require_active(conn,package,request.actor_id)
    row=conn.execute("""SELECT * FROM tycoon.system_offer WHERE id=%s AND actor_id=%s""",
                     (request.offer_id,request.actor_id)).fetchone()
    if not row or row["status"]!="offered":
        raise StateError("objective not awaiting decision")
    if request.decision=="accept":
        if row["deadline_tick"] is not None and binding["tick"]>=row["deadline_tick"]:
            raise StateError("objective deadline elapsed")
        p=row["predicate"]
        d=definitions(package)[0][p["definition_id"]]
        threshold=next(exact(r["at"]) for r in d["ranks"] if r["id"]==p["rank_id"])
        if exact(read(conn,package,request.actor_id,binding["tick"])[0][p["definition_id"]])>=threshold:
            raise StateError("objective already achieved before acceptance")
    after={**row,"status":"active" if request.decision=="accept" else "declined",
           "decided_request":request.context.request_id}
    def apply():
        conn.execute("UPDATE tycoon.system_offer SET status=%s,decided_request=%s WHERE id=%s",
                     (after["status"],after["decided_request"],request.offer_id))
    return binding["tick"],True,{"kind":"host_offer_decision","host_offer":public(after)},apply


def verify_decide(conn,binding,op,data,package):
    require_active(conn,package,data["actor_id"])
    row=conn.execute("SELECT * FROM tycoon.system_offer WHERE id=%s AND actor_id=%s",
                     (UUID(data["offer_id"]),data["actor_id"])).fetchone()
    if (not row or row["decided_request"]!=op["request_id"]
        or row["status"]!=("active" if data["decision"]=="accept" else "declined")
        or op["receipt"]["host_offer"]!=public(row)):
        raise StateError("objective decision verification failed")
    verify_no_reward(conn,op["request_id"])


def expiry_rows(conn,actor,end,exclude=(),verify_request=None):
    rows=conn.execute("""SELECT id,deadline_tick,decided_request FROM tycoon.system_offer
        WHERE actor_id=%s AND deadline_tick<%s
        AND (status IN ('offered','active') OR expired_request=%s)
        ORDER BY deadline_tick,id""",(actor,end,verify_request)).fetchall()
    return [dict(id=str(r["id"]),tick=r["deadline_tick"]+1,
                 previous_status="active" if r["decided_request"] else "offered")
            for r in rows if r["id"] not in exclude]


def plan_expiry(conn,binding,package,rid,end,earned):
    c=host_config(package)
    if c is None or earned.actor is None:
        return None,None
    completed={r["offer_id"] for r in earned.rows if r["offer_id"] is not None}
    rows=expiry_rows(conn,c["actor_id"],end,completed)
    if not rows:
        return None,None
    def apply():
        for r in rows:
            if conn.execute("""UPDATE tycoon.system_offer SET status='expired',expired_request=%s,expired_tick=%s
                WHERE id=%s AND status=%s""",(rid,r["tick"],UUID(r["id"]),r["previous_status"])).rowcount!=1:
                raise StateError("objective expiry conflict")
    return rows,apply


def verify_expiry(conn,binding,op,package):
    c=host_config(package)
    if c is None:
        if "host_expired_offers" in op["receipt"]:
            raise StateError("unexpected objective expiry")
        return
    rid=op["request_id"]
    rows=expiry_rows(conn,c["actor_id"],binding["tick"],verify_request=rid)
    actual=conn.execute("""SELECT id,expired_tick,decided_request,status FROM tycoon.system_offer
        WHERE expired_request=%s ORDER BY expired_tick,id""",(rid,)).fetchall()
    stored=[dict(id=str(r["id"]),tick=r["expired_tick"],
                 previous_status="active" if r["decided_request"] else "offered") for r in actual]
    if (stored!=rows or any(r["status"]!="expired" for r in actual)
        or op["receipt"].get("host_expired_offers")!=(rows or None)):
        raise StateError("objective expiry verification failed")
