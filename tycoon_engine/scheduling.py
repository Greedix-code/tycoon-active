"""Typed scheduling objectives, using pinned activity templates.

Establish authorized reservations only; existing time advancement performs
actual work and completion effects. Scheduling itself never advances time.
"""
from dataclasses import dataclass,replace,asdict
from datetime import datetime
from fractions import Fraction

from .persistence import Context,StateError
from .time_store import _payload,read_state,_state_digest
from .time_activity import Activity,Appointment,Calendar,validate,TimeError,_tick
from .progression import definitions,exact,read,text
from .activity_progression import methods


def interval(start,duration):
    if type(start) is not int or type(duration) is not int or duration<=0:
        raise StateError("invalid schedule interval")
    try:
        _tick(start)
        return _tick(start+duration)
    except TimeError as exc:
        raise StateError(str(exc)) from exc


@dataclass(frozen=True)
class ScheduleActivity:
    context: Context
    template_id: str
    actor_id: str
    start: int
    duration: int
    authority_ref: str

    def payload(self):
        interval(self.start,self.duration)
        return _payload(self,"schedule_activity",template_id=text(self.template_id),
                        actor_id=text(self.actor_id),start=self.start,duration=self.duration)


@dataclass(frozen=True)
class ScheduleAppointment:
    context: Context
    label: str
    start: int
    duration: int
    required: bool
    authority_ref: str

    def payload(self):
        interval(self.start,self.duration)
        if type(self.required) is not bool or len(text(self.label))>120:
            raise StateError("invalid appointment terms")
        return _payload(self,"schedule_appointment",label=self.label,start=self.start,
                        duration=self.duration,required=self.required)


def terms(conn,binding,package,data):
    package.require("time")
    end=interval(data["start"],data["duration"])
    start=data["start"]
    if start<binding["tick"]:
        raise StateError("cannot schedule in the past")
    calendar=Calendar.from_config(package.configuration["time"])
    try:
        calendar.date_at(end)
    except TimeError as exc:
        raise StateError(str(exc)) from exc
    identity=data["request_id"]
    if data["kind"]=="schedule_appointment":
        return Appointment(data["label"]+":"+identity,start,end,data["required"]),None,None
    cfg=package.configuration["time"].get("activity_templates",{}).get(data["template_id"])
    if not cfg:
        raise StateError("unknown configured activity template")
    maximum=cfg["max_duration"]
    if type(maximum) is not int or not 0<data["duration"]<=maximum:
        raise StateError("activity duration outside configured limits")
    rate=exact(cfg.get("rate","1"))
    if rate<=0 or type(cfg.get("exclusive",True)) is not bool:
        raise StateError("invalid activity template")
    actor=data["actor_id"]
    effect,method=cfg.get("completion_effect"),cfg.get("method")
    if effect or method:
        current=read(conn,package,actor,binding["tick"])
        _,effects=definitions(package)
        reserved={r["effect"] for r in package.configuration["progression"].get("breakthroughs",{}).values()}
        if effect and (effect not in effects or effect in reserved):
            raise StateError("invalid configured completion effect")
        if method and method not in methods(package)[1]:
            raise StateError("unknown configured continuous method")
        if method:
            required=methods(package)[1][method].get("knowledge")
            if required and required not in current[2]:
                raise StateError("cultivation method has not been acquired")
        if method and methods(package)[1][method].get("system_guided",False):
            from .host import config as host_config,require_active
            if host_config(package) is None:
                raise StateError("guided mastery requires an active host")
            require_active(conn,package,actor)
    elif not conn.execute("SELECT 1 FROM tycoon.character WHERE id=%s",(actor,)).fetchone() and (
        "world" not in package.capabilities or actor not in package.configuration["world"]["actors"]):
        raise StateError("unknown activity actor")
    resources=(actor,) if cfg.get("exclusive",True) else ()
    return Activity(data["template_id"]+":"+identity,start,end,resources,rate),effect,method


def public(item,effect,method,data):
    result=asdict(item)
    if isinstance(item,Activity):
        result.update(rate=str(item.rate),progress=str(item.progress),
                      exclusive_resources=list(item.exclusive_resources),
                      actor_id=data["actor_id"],template_id=data["template_id"],
                      completion_effect=effect,method=method)
    return result


def plan(conn,binding,request,package):
    import json
    data=json.loads(request.payload())
    before=read_state(conn,binding["tick"])
    item,effect,method=terms(conn,binding,package,data)
    if isinstance(item,Activity):
        after=replace(before,activities=tuple(sorted((*before.activities,item),key=lambda a:a.id)))
    else:
        if item.required and any(a.required and a.status in ("upcoming","started")
            and a.start<item.end and item.start<a.end for a in before.appointments):
            raise StateError("overlapping required appointments")
        after=replace(before,appointments=tuple(sorted((*before.appointments,item),key=lambda a:a.id)))
    try:
        validate(after)
    except TimeError as exc:
        raise StateError(str(exc)) from exc
    def apply():
        if isinstance(item,Activity):
            conn.execute("""INSERT INTO tycoon.activity(id,start_tick,end_tick,exclusive_resources,rate_n,rate_d)
                VALUES (%s,%s,%s,%s,%s,%s)""",
                (item.id,item.start,item.end,list(item.exclusive_resources),item.rate.numerator,item.rate.denominator))
            if effect:
                conn.execute("INSERT INTO tycoon.activity_progression VALUES (%s,%s,%s)",
                             (item.id,data["actor_id"],effect))
            if method:
                conn.execute("INSERT INTO tycoon.continuous_progression VALUES (%s,%s,%s)",
                             (item.id,data["actor_id"],method))
        else:
            conn.execute("INSERT INTO tycoon.appointment VALUES (%s,%s,%s,%s,'upcoming')",
                         (item.id,item.start,item.end,item.required))
    return binding["tick"],True,{"kind":data["kind"],"scheduled":public(item,effect,method,data),
                               "state_digest":_state_digest(after)},apply


def verify(conn,binding,op,data,package):
    item,effect,method=terms(conn,binding,package,data)
    state=read_state(conn,binding["tick"])
    receipt=op["receipt"]
    entries=state.activities if isinstance(item,Activity) else state.appointments
    if (next((r for r in entries if r.id==item.id),None)!=item
        or receipt["scheduled"]!=public(item,effect,method,data)
        or receipt["state_digest"]!=_state_digest(state)):
        raise StateError("schedule verification failed")
    if isinstance(item,Activity):
        for table,key,value in (("activity_progression","effect_id",effect),
                                ("continuous_progression","method_id",method)):
            # Fixed internal identifiers only.
            row=conn.execute("SELECT * FROM tycoon."+table+" WHERE activity_id=%s",(item.id,)).fetchone()
            if row!=({"activity_id":item.id,"actor_id":data["actor_id"],key:value} if value else None):
                raise StateError("schedule binding verification failed")
