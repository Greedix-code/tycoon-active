"""Relational time state and explicit period dispatch for the shared coordinator."""
from dataclasses import asdict, dataclass
from datetime import datetime
from fractions import Fraction
from uuid import UUID

from .persistence import Context, StateError, canonical, digest, _payload
from .time_activity import (Activity, Appointment, Calendar, Pending, Period,
                            TimeError, TimeState, advance, resume, validate)


@dataclass(frozen=True)
class AdvanceTime:
    context: Context
    target: int
    authority_ref: str

    def payload(self):
        if type(self.target) is not int or not 0 <= self.target <= 2**63-1:
            raise StateError("invalid authorized ending tick")
        return _payload(self, "advance_time", target=self.target)


@dataclass(frozen=True)
class ResumeTime:
    context: Context
    pending_id: str
    decision: str
    authority_ref: str

    def payload(self):
        if not isinstance(self.pending_id,str) or not self.pending_id or self.decision not in ("start","continue"):
            raise StateError("invalid continuation")
        return _payload(self,"resume_time",pending_id=self.pending_id,decision=self.decision)


def read_state(conn, tick):
    acts=tuple(Activity(r["id"],r["start_tick"],r["end_tick"],tuple(r["exclusive_resources"]),
                         Fraction(r["rate_n"])/Fraction(r["rate_d"]),
                         Fraction(r["progress_n"])/Fraction(r["progress_d"]),r["halted"])
               for r in conn.execute("SELECT * FROM tycoon.activity ORDER BY id").fetchall())
    appts=tuple(Appointment(r["id"],r["start_tick"],r["end_tick"],r["required"],r["status"])
                for r in conn.execute("SELECT * FROM tycoon.appointment ORDER BY id").fetchall())
    periods=tuple(Period(r["id"],r["next_tick"],r["cadence"],r["interval_ticks"])
                  for r in conn.execute("SELECT * FROM tycoon.period ORDER BY id").fetchall())
    row=conn.execute("SELECT id,kind,tick,target,appointment_id FROM tycoon.time_pending").fetchone()
    state=TimeState(tick,acts,appts,periods,Pending(**row) if row else None)
    validate(state)
    return state


def _snapshot(state):
    return {"tick":state.tick,
            "activities":[{**asdict(a),"rate":str(a.rate),"progress":str(a.progress)} for a in state.activities],
            "appointments":[asdict(a) for a in state.appointments],
            "periods":[asdict(p) for p in state.periods],
            "pending":asdict(state.pending) if state.pending else None}


def _state_digest(state):
    return digest(canonical(_snapshot(state)))


def period_handlers(package, periods):
    """Resolve pinned period identities; reject missing or unsupported handlers."""
    cfg=package.configuration["time"]
    handlers=dict(cfg.get("period_handlers",{}))
    enterprise=cfg.get("enterprise_period")
    world=package.configuration["world"]["period"] if "world" in package.capabilities else None
    from .host_daily import PERIOD
    from .host import config as host_config
    host=PERIOD if host_config(package) is not None else None
    identities=[x for x in (enterprise,world,host) if x is not None]
    if len(set(identities))!=len(identities):
        raise StateError("period identities must differ")
    for identity,handler in handlers.items():
        if not isinstance(identity,str) or not identity.strip():
            raise StateError("invalid period identity")
        if handler=="enterprise" and (identity!=enterprise or "economy" not in package.capabilities):
            raise StateError("invalid enterprise period binding")
        if handler=="world" and identity!=world:
            raise StateError("invalid world period binding")
        if handler=="host_daily" and identity!=host:
            raise StateError("invalid host daily period binding")
        if handler not in ("enterprise","world","host_daily","synthetic_receipt"):
            raise StateError("unsupported period handler")
        if handler=="synthetic_receipt" and cfg.get("period_mode")!="synthetic_receipt":
            raise StateError("synthetic period not enabled")
    for identity,expected in ((enterprise,"enterprise"),(world,"world"),(host,"host_daily")):
        if identity is not None and handlers.get(identity)!=expected:
            raise StateError("missing configured period handler")
    from .obligations import PREFIX
    for p in periods:
        if p.id.startswith(PREFIX):
            if "economy" not in package.capabilities or len(p.id)<=len(PREFIX) or p.id in handlers:
                raise StateError("invalid obligation period identity")
            handlers[p.id]="obligation"
    if any(p.id not in handlers for p in periods):
        raise StateError("unconfigured period handler")
    return handlers


def plan(conn, binding, request, package, *, opening_balances=None,host_projection=None):
    package.require("time")
    cfg=package.configuration["time"]
    try:
        calendar=Calendar.from_config(cfg)
    except (KeyError,TypeError,ValueError) as exc:
        raise StateError("invalid pinned fictional calendar") from exc
    before=read_state(conn,binding["tick"])
    handlers=period_handlers(package,before.periods)
    from .activity_progression import Timeline
    timeline=Timeline(conn,binding,request.context.request_id,package,host_projection=host_projection)
    from .host_offers import OfferBoundaryPlan,contextual_mode,unresolved
    offer_timeline=OfferBoundaryPlan(conn,binding,package,request.context.request_id)
    strict_offers=contextual_mode(package)
    if strict_offers:
        timeline.offer_boundary=lambda tick,due_periods:offer_timeline.step(
            tick,any(handlers.get(p)=="host_daily" for p in due_periods))
        if (isinstance(request,ResumeTime) and before.pending and before.pending.kind=="host_offer"
            and offer_timeline.waiting):
            raise StateError("specify all contextual offers before continuation")
    world=None
    if "world" in package.capabilities:
        from .world import WorldTimeline
        world=WorldTimeline(conn,binding,request.context.request_id,package)
        def world_boundary(tick,due_periods):
            if any(handlers.get(p)=="world" for p in due_periods):
                world.step(tick)
            return world.blocking()
        timeline.world_boundary=world_boundary
    if isinstance(request,ResumeTime) and before.pending and before.pending.kind=="world":
        row=conn.execute("SELECT resolved_request FROM tycoon.world_check WHERE id=%s",
                         (UUID(before.pending.id.removeprefix("world:")),)).fetchone()
        if not row or row["resolved_request"] is None:
            raise StateError("world directive requires manifestation before continuation")
    try:
        result=(advance(before,request.target,calendar=calendar,domain=timeline) if isinstance(request,AdvanceTime)
                else resume(before,request.pending_id,request.decision,calendar=calendar,domain=timeline))
    except TimeError as exc:
        raise StateError(str(exc)) from exc
    after=result.state
    calendar.date_at(after.tick)
    events=[asdict(e) for e in result.occurrences]
    changed=after!=before or bool(events)
    details={"kind":"time","authorized_end":result.authorized_end,"remaining":result.remaining,
             "pending":asdict(after.pending) if after.pending else None,
             "occurrences":events,"state_digest":_state_digest(after)}
    progression_summary,progression_apply=timeline.result(after.tick)
    if progression_summary is not None:
        details["progression"]=progression_summary
        if timeline.milestones.changed:
            details["milestone_progress"]=timeline.milestones.summary()
    from .host_daily import plan as plan_daily
    daily_ticks=[e["tick"] for e in events if e["kind"]=="period_due" and handlers.get(e["source"])=="host_daily"]
    earned_summary,earned_apply=timeline.earned.result(len(daily_ticks))
    if earned_summary is not None:
        details["host_earned"]=earned_summary
    daily_summary,daily_apply,scheduled_credits=plan_daily(conn,binding,package,request.context.request_id,daily_ticks,after.tick,projection=host_projection,earned=timeline.earned)
    if daily_summary is not None:
        details["host_daily"]=daily_summary
    from .host_offers import plan_expiry,plan_checks
    expiry,expiry_apply=plan_expiry(conn,binding,package,request.context.request_id,after.tick,timeline.earned)
    if expiry is not None:
        details["host_expired_offers"]=expiry
    offer_checks,offer_apply=(offer_timeline.result(daily_ticks) if strict_offers else
                              plan_checks(conn,binding,package,request.context.request_id,daily_ticks))
    if offer_checks is not None:
        details["host_offer_checks"]=offer_checks
    enterprise_apply=None
    close_ticks=[e["tick"] for e in events if e["kind"]=="period_due"
                 and handlers.get(e["source"])=="enterprise"]
    obligation_ticks=[(e["tick"],e["source"]) for e in events if e["kind"]=="period_due"
                      and handlers.get(e["source"])=="obligation"]
    if close_ticks or obligation_ticks:
        from .economy import currencies
        from .enterprise import plan_closes
        summary,enterprise_apply=plan_closes(conn,binding['campaign_id'],request.context.request_id,close_ticks,currencies(package),opening_balances=opening_balances,
            scheduled_credits=scheduled_credits,due_obligations=obligation_ticks)
        details["enterprise"]=summary
        if obligation_ticks:
            details["obligations"]=summary["obligations"]
    world_apply=None
    if world is not None:
        world_summary,world_apply=world.result()
        if world_summary is not None:
            details["world"]=world_summary
    def apply():
        if progression_apply is not None:
            progression_apply()
        if earned_apply is not None:
            earned_apply()
        if expiry_apply is not None:
            expiry_apply()
        if daily_apply is not None:
            daily_apply()
        if offer_apply is not None:
            offer_apply()
        if enterprise_apply is not None:
            enterprise_apply()
        if world_apply is not None:
            world_apply()
        for a,old in zip(after.activities,before.activities):
            if a!=old:
                conn.execute("UPDATE tycoon.activity SET progress_n=%s,progress_d=%s,halted=%s WHERE id=%s",
                             (a.progress.numerator,a.progress.denominator,a.halted,a.id))
        for a,old in zip(after.appointments,before.appointments):
            if a!=old:
                conn.execute("UPDATE tycoon.appointment SET status=%s WHERE id=%s",(a.status,a.id))
        for p,old in zip(after.periods,before.periods):
            if p!=old:
                conn.execute("UPDATE tycoon.period SET next_tick=%s WHERE id=%s",(p.next_tick,p.id))
        if after.pending!=before.pending:
            if after.pending:
                p=after.pending
                conn.execute("""INSERT INTO tycoon.time_pending(singleton,id,kind,tick,target,appointment_id)
                    VALUES (true,%s,%s,%s,%s,%s) ON CONFLICT(singleton) DO UPDATE
                    SET id=excluded.id,kind=excluded.kind,tick=excluded.tick,target=excluded.target,
                        appointment_id=excluded.appointment_id""",
                    (p.id,p.kind,p.tick,p.target,p.appointment_id))
            else:
                conn.execute("DELETE FROM tycoon.time_pending WHERE singleton")
        if events:
            with conn.cursor() as cur:
                cur.executemany("""INSERT INTO tycoon.time_occurrence(kind,source,tick,request_id,ordinal)
                    VALUES (%s,%s,%s,%s,%s)""",
                    [(e["kind"],e["source"],e["tick"],request.context.request_id,i) for i,e in enumerate(events)])
    return after.tick,changed,details,apply


def verify_time(conn,binding,op,data,package):
    state=read_state(conn,binding["tick"])
    receipt=op["receipt"]
    rows=conn.execute("""SELECT kind,source,tick FROM tycoon.time_occurrence
        WHERE request_id=%s ORDER BY ordinal""",(op["request_id"],)).fetchall()
    target=receipt["authorized_end"]
    if (receipt["kind"]!="time" or receipt["state_digest"]!=_state_digest(state)
        or receipt["occurrences"]!=rows or receipt["remaining"]!=target-state.tick
        or target<state.tick or receipt["pending"]!=(asdict(state.pending) if state.pending else None)
        or (data["kind"]=="advance_time" and target!=data["target"])
        or (state.pending and state.pending.target!=target)):
        raise StateError("independent time verification failed")
    if "progression" in receipt:
        from .activity_progression import verify
        verify(conn,binding,op,package)
    elif conn.execute("SELECT 1 FROM tycoon.progression_application WHERE request_id=%s",
                      (op["request_id"],)).fetchone():
        raise StateError("unexpected activity progression")
    handlers=period_handlers(package,state.periods)
    from .host_daily import verify as verify_daily
    daily_ticks=[e["tick"] for e in rows if e["kind"]=="period_due" and handlers.get(e["source"])=="host_daily"]
    from .host_earned import verify as verify_earned
    verify_earned(conn,binding,op,package,len(daily_ticks))
    verify_daily(conn,binding,op,package,daily_ticks)
    from .host_offers import verify_checks,verify_expiry,STREAMS
    verify_expiry(conn,binding,op,package)
    verify_checks(conn,binding,op,package,daily_ticks)
    from .host_offers import contextual_mode,unresolved
    if contextual_mode(package):
        from .host import config as host_config
        waiting=unresolved(conn,host_config(package)["actor_id"])
        if any(r["tick"]!=state.tick for r in waiting):
            raise StateError("contextual offer boundary verification failed")
        if waiting and (not state.pending or (state.pending.kind!="world" and
                (state.pending.kind!="host_offer" or state.pending.id!="host_offer:"+str(waiting[0]["id"])))):
            raise StateError("missing contextual offer continuation")
        if not waiting and state.pending and state.pending.kind=="host_offer":
            raise StateError("unexpected contextual offer continuation")
    # Both domains verify their independent stream sets, and no extra RNG
    # stream may be smuggled into an otherwise valid time operation.
    streams={r["stream"] for r in conn.execute(
        "SELECT DISTINCT stream FROM tycoon.rng_draw WHERE request_id=%s",(op["request_id"],)).fetchall()}
    allowed=set(STREAMS) if daily_ticks else set()
    if any(e["kind"]=="period_due" and handlers.get(e["source"])=="world" for e in rows):
        allowed.add("world.conflict")
    if streams-allowed:
        raise StateError("unexpected time random stream")
    close_ticks=[e["tick"] for e in rows if e["kind"]=="period_due"
                 and handlers.get(e["source"])=="enterprise"]
    obligation_ticks=[(e["tick"],e["source"]) for e in rows if e["kind"]=="period_due"
                      and handlers.get(e["source"])=="obligation"]
    if close_ticks or obligation_ticks:
        if "enterprise" not in receipt or receipt.get("obligations",[])!=receipt["enterprise"].get("obligations",[]):
            raise StateError("missing economic period settlement")
        from .enterprise import verify_closes
        verify_closes(conn,op["request_id"],receipt["enterprise"])
        from .obligations import verify_due
        verify_due(conn,binding,op,obligation_ticks)
    elif "enterprise" in receipt or "obligations" in receipt or conn.execute(
            "SELECT 1 FROM tycoon.settlement WHERE request_id=%s AND kind='enterprise'",
            (op["request_id"],)).fetchone():
        raise StateError("unexpected economic period settlement")
    if "world" in package.capabilities:
        from .world import config as world_config,verify as verify_world
        period=world_config(package)["period"]
        ticks=[e["tick"] for e in rows if e["kind"]=="period_due" and e["source"]==period]
        if ticks:
            verify_world(conn,binding,op,ticks,package)
        elif "world" in receipt:
            raise StateError("unexpected world settlement")
        blockers=conn.execute("""SELECT id FROM tycoon.world_check
            WHERE resolved_request IS NULL AND directive->>'blocking'='true'
            ORDER BY id""").fetchall()
        if blockers:
            if (not state.pending or state.pending.kind!="world"
                or state.pending.id!="world:"+str(blockers[0]["id"])):
                raise StateError("world interruption verification failed")
        elif state.pending and state.pending.kind=="world":
            raise StateError("missing world interruption")
    return receipt


def view(conn,binding):
    return _snapshot(read_state(conn,binding["tick"]))
