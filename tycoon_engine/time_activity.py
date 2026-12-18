"""Deterministic time-domain planner, independent of storage and transport.

The coordinator must persist the returned state and occurrences atomically.
This module does not open a database, infer player authority, or run wall-clock work.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
from datetime import datetime, timedelta
from fractions import Fraction
from typing import Literal


class TimeError(ValueError):
    pass


def _tick(value):
    if type(value) is not int or not 0 <= value <= 2**63 - 1:
        raise TimeError("invalid tick")
    return value


@dataclass(frozen=True)
class Calendar:
    """Gregorian fictional calendar, one minute per tick, no real-world DST."""
    epoch: datetime
    offset_minutes: int = 0

    def __post_init__(self):
        if (not isinstance(self.epoch,datetime) or self.epoch.tzinfo is not None
            or self.epoch.second or self.epoch.microsecond):
            raise TimeError("calendar epoch must be a naive whole minute")
        if type(self.offset_minutes) is not int:
            raise TimeError("calendar offset must be exact integer minutes")
        self.date_at(0)

    @classmethod
    def from_config(cls, config):
        """Reference epoch and fixed civil offset; legacy configurations default to zero."""
        try:
            return cls(datetime.fromisoformat(config["epoch"]),config.get("offset_minutes",0))
        except (KeyError,TypeError,ValueError) as exc:
            raise TimeError("invalid pinned fictional calendar") from exc

    def reference_date_at(self, tick):
        try:
            return self.epoch + timedelta(minutes=_tick(tick))
        except OverflowError as exc:
            raise TimeError("calendar range exceeded") from exc

    def date_at(self, tick, *, offset_minutes=None):
        offset=self.offset_minutes if offset_minutes is None else offset_minutes
        if type(offset) is not int:
            raise TimeError("calendar offset must be exact integer minutes")
        try:
            return self.reference_date_at(tick)+timedelta(minutes=offset)
        except OverflowError as exc:
            raise TimeError("calendar range exceeded") from exc

    def civil_day(self,tick):
        """Campaign day ordinal uses the fixed opening jurisdiction, not travel or wall time."""
        return (self.date_at(tick).date()-self.date_at(0).date()).days+1

    def next_boundary(self, tick, cadence):
        now = self.date_at(tick)
        try:
            if cadence == "daily":
                then = now.replace(hour=0, minute=0) + timedelta(days=1)
            elif cadence == "monthly":
                year, month = (now.year + 1, 1) if now.month == 12 else (now.year, now.month + 1)
                then = datetime(year, month, 1)
            else:
                raise TimeError("unsupported calendar cadence")
            delta = then - self.date_at(0)
            return _tick(delta.days * 1440 + delta.seconds // 60)
        except (OverflowError, ValueError) as exc:
            raise TimeError("calendar boundary outside supported range") from exc


@dataclass(frozen=True)
class Activity:
    id: str
    start: int
    end: int
    exclusive_resources: tuple[str, ...] = ()
    rate: Fraction = Fraction(1)
    progress: Fraction = Fraction(0)
    halted: bool = False


@dataclass(frozen=True)
class Appointment:
    id: str
    start: int
    end: int
    required: bool = True
    status: Literal["upcoming", "started", "completed", "cancelled"] = "upcoming"


@dataclass(frozen=True)
class Period:
    id: str
    next_tick: int
    cadence: Literal["fixed", "daily", "monthly"]
    interval: int = 0


@dataclass(frozen=True)
class Occurrence:
    kind: str
    source: str
    tick: int

    @property
    def identity(self):
        return (self.kind, self.source, self.tick)


@dataclass(frozen=True)
class Pending:
    id: str
    kind: Literal["appointment", "work_limit", "resource_limit", "world", "host_offer"]
    tick: int
    target: int
    appointment_id: str | None = None


@dataclass(frozen=True)
class TimeState:
    tick: int = 0
    activities: tuple[Activity, ...] = ()
    appointments: tuple[Appointment, ...] = ()
    periods: tuple[Period, ...] = ()
    pending: Pending | None = None


@dataclass(frozen=True)
class TimeResult:
    state: TimeState
    occurrences: tuple[Occurrence, ...]
    authorized_end: int

    @property
    def remaining(self):
        return self.authorized_end - self.state.tick


def _unique(items):
    ids = [a.id for a in items]
    if any(not isinstance(i, str) or not i.strip() for i in ids) or len(set(ids)) != len(ids):
        raise TimeError("missing or duplicate domain identity")


def validate(state):
    _tick(state.tick)
    for collection in (state.activities, state.appointments, state.periods):
        _unique(collection)
    for a in state.activities:
        if _tick(a.start) >= _tick(a.end):
            raise TimeError("invalid activity interval")
        if not isinstance(a.rate, Fraction) or not isinstance(a.progress, Fraction) or a.rate < 0 or a.progress < 0:
            raise TimeError("activity requires nonnegative exact rate and progress")
        if type(a.halted) is not bool:
            raise TimeError("invalid activity state")
        if len(set(a.exclusive_resources)) != len(a.exclusive_resources):
            raise TimeError("duplicate resource allocation")
    # A resource's adjacent reservations must not overlap. Independent/passive
    # activities may overlap; no actor-wide ban on concurrent work.
    reservations = {}
    for a in state.activities:
        if a.halted:
            continue
        for resource in a.exclusive_resources:
            if not isinstance(resource, str) or not resource.strip():
                raise TimeError("invalid exclusive resource")
            reservations.setdefault(resource, []).append((a.start, a.end))
    for ranges in reservations.values():
        ranges.sort()
        if any(previous[1] > current[0] for previous, current in zip(ranges, ranges[1:])):
            raise TimeError("incompatible overlapping activities")
    for a in state.appointments:
        if (_tick(a.start) >= _tick(a.end) or type(a.required) is not bool
                or a.status not in ("upcoming", "started", "completed", "cancelled")):
            raise TimeError("invalid appointment")
        if a.required and a.status == "upcoming" and a.start < state.tick:
            raise TimeError("required appointment was skipped")
        if a.status == "started" and not a.start <= state.tick <= a.end:
            raise TimeError("invalid started appointment")
    for p in state.periods:
        if _tick(p.next_tick) < state.tick:
            raise TimeError("period cursor was skipped")
        if p.cadence not in ("fixed", "daily", "monthly"):
            raise TimeError("unsupported cadence")
        if p.cadence == "fixed" and (type(p.interval) is not int or p.interval <= 0):
            raise TimeError("period must advance")
    if state.pending:
        p = state.pending
        if p.tick != state.tick or _tick(p.target) < state.tick:
            raise TimeError("invalid pending boundary")
        if p.kind == "appointment":
            if not any(a.id == p.appointment_id and a.required and a.status == "upcoming"
                       and a.start == state.tick for a in state.appointments):
                raise TimeError("missing pending appointment")
        elif p.kind not in ("work_limit","resource_limit","world","host_offer") or p.appointment_id is not None:
            raise TimeError("invalid pending kind")


def next_appointment(state):
    """The next upcoming appointment, not one already entered."""
    upcoming = [a for a in state.appointments if a.status == "upcoming" and a.start >= state.tick]
    return min(upcoming, key=lambda a: (a.start, a.id), default=None)


def advance(state, target, *, calendar=None, max_boundaries=10000, domain=None):
    """Plan a previously authorized bounded interval. No authority is inferred.

    A blocking appointment or bounded-work continuation is returned as state.
    Period occurrences are mechanical triggers, not completed economic settlements.
    The caller must apply dependent domain effects before committing the plan.
    """
    validate(state)
    _tick(target)
    if target < state.tick:
        raise TimeError("time cannot reverse")
    if state.pending:
        raise TimeError("resolve pending requirement first")
    if type(max_boundaries) is not int or max_boundaries < 1:
        raise TimeError("invalid processing limit")
    if any(p.cadence != "fixed" for p in state.periods) and calendar is None:
        raise TimeError("calendar required")
    return _advance(state, target, calendar, max_boundaries, domain)


def _advance(state, target, calendar, max_boundaries, domain):
    events = []
    boundaries = 0
    # Identities do not change during advancement; preserve deterministic order once.
    state = replace(state, activities=tuple(sorted(state.activities,key=lambda a:a.id)),
                    appointments=tuple(sorted(state.appointments,key=lambda a:a.id)),
                    periods=tuple(sorted(state.periods,key=lambda p:p.id)))
    while True:
        tick = state.tick
        # Complete only appointments actually started, and drain period cursors
        # before exposing a blocking appointment at the same tick.
        appointments = []
        for a in state.appointments:
            if a.status == "started" and a.end == tick:
                events.append(Occurrence("appointment_elapsed", a.id, tick))
                a = replace(a, status="completed")
            appointments.append(a)
        periods = []
        due_periods=[]
        for p in state.periods:
            if p.next_tick == tick:
                events.append(Occurrence("period_due", p.id, tick))
                due_periods.append(p.id)
                following = _tick(tick + p.interval) if p.cadence == "fixed" else calendar.next_boundary(tick, p.cadence)
                if following <= tick:
                    raise TimeError("period failed to advance")
                p = replace(p, next_tick=following)
            periods.append(p)
        state = replace(state, appointments=tuple(appointments), periods=tuple(periods))
        offer=None
        if domain is not None and hasattr(domain,"offer_boundary"):
            offer=domain.offer_boundary(tick,due_periods)
        if domain is not None and hasattr(domain,"world_boundary"):
            blocking=domain.world_boundary(tick,due_periods)
            if blocking:
                pending=Pending("world:"+blocking,"world",tick,target)
                return TimeResult(replace(state,pending=pending),tuple(events),target)
        if offer:
            pending=Pending("host_offer:"+offer,"host_offer",tick,target)
            return TimeResult(replace(state,pending=pending),tuple(events),target)
        due = next((a for a in state.appointments
                    if a.required and a.status == "upcoming" and a.start == tick), None)
        if due:
            pending = Pending(f"appointment:{due.id}:{tick}", "appointment", tick, target, due.id)
            return TimeResult(replace(state, pending=pending), tuple(events), target)
        if domain is not None and hasattr(domain,"cultivation_halts"):
            halted=domain.cultivation_halts(state)
            if halted:
                events.extend(Occurrence("activity_halted",a,tick) for a in halted)
                state=replace(state,activities=tuple(replace(a,halted=True) if a.id in halted else a for a in state.activities))
        if tick == target:
            return TimeResult(state, tuple(events), target)
        if domain is not None:
            halted=domain.blocked(state)
            if halted:
                events.extend(Occurrence("activity_halted",a,tick) for a in halted)
                activities=tuple(replace(a,halted=True) if a.id in halted else a for a in state.activities)
                pending=Pending(f"resource:{tick}:{target}","resource_limit",tick,target)
                return TimeResult(replace(state,activities=activities,pending=pending),tuple(events),target)
        if boundaries >= max_boundaries:
            pending = Pending(f"work:{tick}:{target}", "work_limit", tick, target)
            return TimeResult(replace(state, pending=pending), tuple(events), target)

        # Jump between meaningful boundaries, not individual minutes.
        candidates = [target]
        candidates.extend(a.end for a in state.activities if not a.halted and tick < a.end <= target)
        candidates.extend(a.start for a in state.appointments
                          if a.required and a.status == "upcoming" and tick < a.start <= target)
        candidates.extend(a.end for a in state.appointments
                          if a.status == "started" and tick < a.end <= target)
        candidates.extend(p.next_tick for p in state.periods if tick < p.next_tick <= target)
        boundary = min(candidates)
        if domain is not None:
            upper=boundary
            boundary=domain.limit(state,upper)
            if not tick<boundary<=upper:
                raise TimeError("invalid domain boundary")
            domain.accrue(state,boundary)
        activities = []
        completed=[]
        for a in state.activities:
            elapsed = 0 if a.halted else max(0, min(boundary, a.end) - max(tick, a.start))
            if elapsed:
                a = replace(a, progress=a.progress + a.rate * elapsed)
                if boundary == a.end:
                    events.append(Occurrence("activity_completed", a.id, boundary))
                    completed.append(a.id)
            activities.append(a)
        state = replace(state, tick=boundary, activities=tuple(activities))
        if domain is not None:
            domain.complete(completed,boundary)
        boundaries += 1


def resume(state, pending_id, decision, *, calendar=None, max_boundaries=10000, domain=None):
    """Resume the recorded interval, not a new unbounded authorization.

    'start' establishes actual appointment entry; elapsed appointment time
    is not a fabricated narrative outcome. Work-limit continuation is mechanical.
    """
    validate(state)
    pending = state.pending
    if pending is None or pending.id != pending_id:
        raise TimeError("unknown pending requirement")
    if pending.kind == "appointment":
        if decision != "start":
            raise TimeError("appointment requires actual entry decision")
        appointments = tuple(replace(a, status="started") if a.id == pending.appointment_id else a
                             for a in state.appointments)
        state = replace(state, appointments=appointments)
    elif decision != "continue":
        raise TimeError("invalid work continuation")
    return advance(replace(state, pending=None), pending.target,
                   calendar=calendar, max_boundaries=max_boundaries,domain=domain)
