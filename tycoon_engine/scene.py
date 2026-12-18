"""Bounded, consistent scene retrieval. Narrative anchors are not mechanical state."""
from dataclasses import dataclass,asdict
from datetime import datetime
from uuid import UUID

from .persistence import Context,StateError
from .time_store import _payload
from .time_activity import Calendar


def short(value,limit):
    if not isinstance(value,str) or not value.strip() or len(value)>limit:
        raise StateError("invalid scene text")
    return value


def identities(items):
    if not isinstance(items,tuple) or len(items)>20:
        raise StateError("invalid scene identities")
    for item in items:
        short(item,120)
    if len(set(items))!=len(items):
        raise StateError("duplicate scene identity")
    return list(items)


@dataclass(frozen=True)
class SetScene:
    context: Context
    location: str
    participants: tuple[str,...]
    objective: str
    authority_ref: str

    def payload(self):
        return _payload(self,"set_scene",location=short(self.location,200),
                        participants=identities(self.participants),objective=short(self.objective,500))


@dataclass(frozen=True)
class RecordThread:
    context: Context
    thread_id: str
    location: str
    entities: tuple[str,...]
    summary: str
    visibility: str
    status: str
    authority_ref: str

    def payload(self):
        if self.visibility not in ("gm","player") or self.status not in ("open","closed"):
            raise StateError("invalid thread state")
        return _payload(self,"record_thread",thread_id=short(self.thread_id,120),
                        location=short(self.location,200),entities=identities(self.entities),
                        summary=short(self.summary,1000),visibility=self.visibility,status=self.status)


def plan(conn,binding,request,package):
    if isinstance(request,SetScene):
        if "world" in package.capabilities:
            actors=package.configuration["world"]["actors"]
            if any(a not in actors for a in request.participants):
                raise StateError("unknown scene participant")
        result={"location":request.location,"participants":list(request.participants),
                "objective":request.objective}
        def apply():
            conn.execute("""INSERT INTO tycoon.scene_anchor(location,participants,objective,updated_request)
                VALUES (%s,%s,%s,%s) ON CONFLICT(singleton) DO UPDATE SET location=excluded.location,
                participants=excluded.participants,objective=excluded.objective,updated_request=excluded.updated_request""",
                (request.location,list(request.participants),request.objective,request.context.request_id))
        return binding["tick"],True,{"kind":"set_scene","scene":result},apply
    result={"id":request.thread_id,"location":request.location,"entities":list(request.entities),
            "summary":request.summary,"visibility":request.visibility,"status":request.status}
    old=conn.execute("SELECT * FROM tycoon.narrative_thread WHERE id=%s",(request.thread_id,)).fetchone()
    if not old and request.status=="closed":
        raise StateError("unknown thread")
    # Never silently disclose private narrative through a mutable record.
    if old and old["visibility"]!=request.visibility:
        raise StateError("thread visibility cannot be changed")
    def apply():
        conn.execute("""INSERT INTO tycoon.narrative_thread
            (id,location,entities,summary,visibility,status,updated_request)
            VALUES (%s,%s,%s,%s,%s,%s,%s) ON CONFLICT(id) DO UPDATE SET
            location=excluded.location,entities=excluded.entities,summary=excluded.summary,
            status=excluded.status,updated_request=excluded.updated_request""",
            (request.thread_id,request.location,list(request.entities),request.summary,
             request.visibility,request.status,request.context.request_id))
    return binding["tick"],True,{"kind":"record_thread","thread":result},apply


def verify(conn,binding,op,data,package):
    if data["kind"]=="set_scene":
        row=conn.execute("SELECT * FROM tycoon.scene_anchor").fetchone()
        expected={k:data[k] for k in ("location","participants","objective")}
        label="scene"
    else:
        row=conn.execute("SELECT * FROM tycoon.narrative_thread WHERE id=%s",(data["thread_id"],)).fetchone()
        expected={"id":data["thread_id"],**{k:data[k] for k in
                  ("location","entities","summary","visibility","status")}}
        label="thread"
    if (not row or row["updated_request"]!=op["request_id"]
        or {k:row[k] for k in expected}!=expected or op["receipt"][label]!=expected):
        raise StateError("scene continuity verification failed")


def appointment(row,calendar):
    if row is None:
        return None
    return {"id":row["id"],"start":calendar.date_at(row["start_tick"]).isoformat(timespec="minutes"),
            "end":calendar.date_at(row["end_tick"]).isoformat(timespec="minutes"),
            "required":row["required"],"status":row["status"]}


def opening_anchor(package):
    """Pinned initial scene, superseded by the first actual scene operation."""
    from collections.abc import Mapping
    anchor=package.configuration.get("time",{}).get("opening_scene")
    if anchor is None:
        return None
    if not isinstance(anchor,Mapping) or set(anchor)!={"location","participants","objective"}:
        raise StateError("invalid opening scene")
    participants=identities(anchor["participants"])
    if "world" in package.capabilities and any(
        a not in package.configuration["world"]["actors"] for a in participants):
        raise StateError("unknown opening scene participant")
    return {"location":short(anchor["location"],200),"participants":participants,
            "objective":short(anchor["objective"],500)}


def build(conn,binding,package,visibility="gm",limit=10,*,compact=False):
    if visibility not in ("gm","player") or type(limit) is not int or not 1<=limit<=30:
        raise StateError("invalid scene view")
    if binding["verification_required"] is not None:
        raise StateError("verification required")
    gm=visibility=="gm"
    tick=binding["tick"]
    anchor=conn.execute("SELECT location,participants,objective FROM tycoon.scene_anchor").fetchone()
    if anchor is None:
        anchor=opening_anchor(package)
    result={"campaign_id":str(binding["campaign_id"]),"generation":binding["generation"],
            "revision":binding["revision"],"tick":tick,"module_id":binding["module_id"],
            "location":anchor["location"] if anchor else None,
            "participants":anchor["participants"] if anchor else [],
            "scene_objective":anchor["objective"] if anchor and gm else None}
    if compact:
        result["context_mode"]="operation"
    participants=result["participants"]
    location=result["location"]
    if "time" in package.capabilities:
        calendar=Calendar.from_config(package.configuration["time"])
        now=calendar.date_at(tick)
        upcoming=conn.execute("""SELECT * FROM tycoon.appointment WHERE status='upcoming' AND start_tick>=%s
            ORDER BY start_tick,id LIMIT 1""",(tick,)).fetchone()
        current=conn.execute("""SELECT * FROM tycoon.appointment WHERE status='started'
            AND start_tick<=%s AND end_tick>=%s ORDER BY start_tick,id LIMIT %s""",(tick,tick,limit+1)).fetchall()
        if "offset_minutes" in package.configuration["time"]:
            result.update(reference_date_time=calendar.reference_date_at(tick).isoformat(timespec="minutes"),
                          civil_offset_minutes=calendar.offset_minutes,campaign_day=calendar.civil_day(tick))
        result.update(date_time=now.isoformat(timespec="minutes"),
            next_appointment=appointment(upcoming,calendar),
            next_today=appointment(upcoming,calendar) if upcoming and calendar.date_at(upcoming["start_tick"]).date()==now.date() else None,
            current_appointments=[appointment(r,calendar) for r in current[:limit]],
            current_appointments_truncated=len(current)>limit)
        pending=conn.execute("SELECT id,kind,tick,target,appointment_id FROM tycoon.time_pending").fetchone()
        # Private generation/manifestation work is not a player decision.
        if not gm and pending and pending["kind"]=="host_offer":
            result["pending"]=None
        else:
            result["pending"]=pending if gm or not pending or pending["kind"]!="world" else {"kind":"world","tick":pending["tick"]}
        if gm and not compact:
            acts=conn.execute("""SELECT id,end_tick,progress_n,progress_d FROM tycoon.activity
                WHERE NOT halted AND start_tick<=%s AND end_tick>%s ORDER BY end_tick,id LIMIT %s""",
                (tick,tick,limit+1)).fetchall()
            from fractions import Fraction
            result["activities"]=[{"id":r["id"],"end_tick":r["end_tick"],
                "progress":str(Fraction(r["progress_n"])/Fraction(r["progress_d"]))} for r in acts[:limit]] if gm else []
            result["activities_truncated"]=gm and len(acts)>limit
    if not compact:
        threads=conn.execute("""SELECT t.id,t.location,t.entities,t.summary,t.visibility,t.status,t.updated_request
            FROM tycoon.narrative_thread t JOIN tycoon.operation o ON o.request_id=t.updated_request
            WHERE o.verified AND t.status='open' AND (%s OR t.visibility='player')
            AND (t.location=%s OR t.entities && %s::text[])
            ORDER BY o.result_revision DESC,t.id LIMIT %s""",
            (gm,location,participants,limit+1)).fetchall()
        result["threads"]=[{**r,"updated_request":str(r["updated_request"])} for r in threads[:limit]]
        result["threads_truncated"]=len(threads)>limit
        # Untagged facts remain a bounded recent-history fallback, not a claim of relevance.
        facts=conn.execute("""SELECT f.fact_id,f.tick,f.fact,f.visibility FROM tycoon.narrative_fact f
            JOIN tycoon.operation o ON o.request_id=f.fact_id
            WHERE o.verified AND (%s OR f.visibility='player')
            ORDER BY o.result_revision DESC LIMIT %s""",(gm,limit+1)).fetchall()
        result["recent_facts"]=[{**r,"fact_id":str(r["fact_id"])} for r in facts[:limit]]
        result["recent_facts_truncated"]=len(facts)>limit
    if "world" in package.capabilities:
        if gm:
            if not compact:
                actors=package.configuration["world"]["actors"]
                result["actor_profiles"]=[{"id":a,"name":actors[a]["name"],"motive":actors[a]["motive"]}
                                          for a in participants if a in actors]
                beliefs=conn.execute("""SELECT actor_id,fact_id,belief,provenance FROM tycoon.actor_belief
                    WHERE actor_id=ANY(%s) ORDER BY actor_id,fact_id LIMIT %s""",(participants,limit+1)).fetchall()
                result["actor_beliefs"]=beliefs[:limit]
                result["actor_beliefs_truncated"]=len(beliefs)>limit
            # Immediate obligations never compete with the ordinary list budget.
            required=conn.execute("""SELECT directive FROM tycoon.world_check
                WHERE resolved_request IS NULL AND directive->>'blocking'='true' ORDER BY tick,id""").fetchall()
            result["required_directives"]=[r["directive"] for r in required]
            optional=conn.execute("""SELECT directive FROM tycoon.world_check WHERE resolved_request IS NULL
                AND directive IS NOT NULL AND directive->>'blocking'='false'
                AND (directive->>'actor_id'=ANY(%s) OR directive->>'target_id'=ANY(%s))
                ORDER BY tick,id LIMIT %s""",(participants,participants,limit+1)).fetchall()
            result["directives"]=[r["directive"] for r in optional[:limit]]
            result["directives_truncated"]=len(optional)>limit
        else:
            rows=conn.execute("""SELECT tick,manifestation FROM tycoon.world_check
                WHERE resolved_request IS NOT NULL AND directive->>'visibility'='player'
                ORDER BY tick DESC,id LIMIT %s""",(limit+1,)).fetchall()
            result["manifested_events"]=rows[:limit]
            result["manifested_events_truncated"]=len(rows)>limit
    if gm and "system" in package.capabilities:
        from .host import config as host_config,view as host_view
        host=host_config(package)
        if host is not None:
            result["host"]=host_view(conn,package,host["actor_id"])
            if result["host"]["status"]=="dormant":
                return result
            from .host_draw import pending
            result["host_pending_awards"]=pending(conn,host["actor_id"],limit)
            from .host_offers import candidates
            result["host_offer_candidates"]=candidates(conn,host["actor_id"],limit)
        from .rewards import public
        rows=conn.execute("""SELECT * FROM tycoon.reward WHERE actor_id=ANY(%s) AND status<>'delivered'
            ORDER BY selected_tick,id LIMIT %s""",(participants,limit+1)).fetchall()
        result["pending_rewards"]=[{"actor_id":r["actor_id"],**public(r)} for r in rows[:limit]]
        result["pending_rewards_truncated"]=len(rows)>limit
    return result


def operation_context(conn,binding,package,request_id,limit=10,*,operation=None):
    """Internal GM envelope: verified historical outcome, fresh current scene.

    Deliberately do not present a historical receipt as current state. This is
    a read-only composition point for the ordinary gameplay operation adapter.
    """
    if not isinstance(request_id,UUID):
        raise StateError("invalid operation identity")
    if binding["verification_required"] is not None:
        raise StateError("verification required")
    op=operation
    if op is None:
        op=conn.execute("SELECT * FROM tycoon.operation WHERE request_id=%s",(request_id,)).fetchone()
    if not op or op["request_id"]!=request_id or not op["verified"] or op["generation"]!=binding["generation"]:
        raise StateError("unknown verified operation in current generation")
    receipt=op["receipt"]
    # Opening time is the preceding changed revision's ending time.
    from .persistence import operation_opening_tick
    start=operation_opening_tick(conn,binding,op)
    clock={"opening_tick":start,"ending_tick":receipt["tick"]}
    if "time" in package.capabilities:
        calendar=Calendar.from_config(package.configuration["time"])
        clock.update(opening_date_time=calendar.date_at(start).isoformat(timespec="minutes") if start is not None else None,
                     ending_date_time=calendar.date_at(receipt["tick"]).isoformat(timespec="minutes"))
    outcome={"kind":receipt.get("kind","record_fact"),**clock}
    for key in ("fact","visibility","scene","thread","settlement","title_owner","balances",
                "reward","mission","directive","authorized_end","remaining","pending","purchase_completed","scheduled","formation","exchange","host","award","sign_in","store","host_spending","award_specification","award_completion","host_offer","host_earned","host_expired_offers","site","site_claim","custody","resource_offer","resource_purchase","resource_use","definition","character","world_actor","world_agenda","world_tension","entity","entity_type","record_type","world_id","purchase_id","classification","evidence_ref","net_consideration_minor","original_rate","obligation","obligations","obligation_id","obligation_close","reason","arrears_before_minor","arrears_after_minor","paid_minor"):
        if key in receipt:
            outcome[key]=receipt[key]
    if receipt.get("kind")=="breakthrough":
        outcome["breakthrough"]={k:receipt[k] for k in ("actor_id","rule_id","source_id","status")}
    if receipt.get("kind")=="world_development":
        outcome["development"]={k:receipt[k] for k in ("tension_id","actor_id","grievance_before",
            "grievance_after","belief_after","material_change","reactive_check")}
    if "benefit" in receipt:
        outcome["benefit_delta_minor"]=receipt["benefit"]["delta_minor"]
    if "enterprise" in receipt:
        e=receipt["enterprise"]
        outcome["enterprise"]={k:e[k] for k in ("count","totals_minor","change") if k in e}
    if "occurrences" in receipt:
        outcome["occurrence_count"]=len(receipt["occurrences"])
        outcome["occurrences"]=receipt["occurrences"][:limit]
    # Preserve exact signed aggregate postings. Never derive cash changes
    # from prose, a forecast or a current balance.
    if "economy" in package.capabilities:
        rows=conn.execute("""SELECT p.account_id,s.currency,sum(p.delta) AS delta
            FROM tycoon.posting p JOIN tycoon.settlement s ON s.id=p.settlement_id
            WHERE s.request_id=%s GROUP BY p.account_id,s.currency
            HAVING sum(p.delta)<>0 ORDER BY p.account_id,s.currency LIMIT %s""",
            (request_id,limit+1)).fetchall()
        outcome["cash_changes"]=[{**r,"delta":str(int(r["delta"]))} for r in rows[:limit]]
        outcome["cash_changes_truncated"]=len(rows)>limit
    if "progression" in package.capabilities:
        rows=conn.execute("""SELECT actor_id,effect_id,count(*) AS count
            FROM tycoon.progression_application WHERE request_id=%s
            GROUP BY actor_id,effect_id ORDER BY actor_id,effect_id LIMIT %s""",
            (request_id,limit+1)).fetchall()
        outcome["applied_effects"]=rows[:limit]
        outcome["applied_effects_truncated"]=len(rows)>limit
        ranks=receipt.get("rank_changes",receipt.get("progression",{}).get("rank_changes",[]))
        outcome["rank_changes"]=ranks[:limit]
        outcome["rank_changes_truncated"]=len(ranks)>limit
    if "rewards" in receipt:
        outcome["rewards"]=receipt["rewards"][:limit]
        outcome["reward_count"]=len(receipt["rewards"])
    if "milestone_progress" in receipt:
        changes=receipt["milestone_progress"]
        for key in ("milestones","evolution"):
            outcome[key]=changes.get(key,[])[:limit]
            outcome[key+"_count"]=len(changes.get(key,[]))
    if "world" in receipt:
        world=receipt["world"]
        outcome["opportunities"]=[r for r in world["agendas"] if r["opportunity"]][:limit]
        outcome["world_check_count"]=len(world["checks"])
    return {"status":"verified" if op["result_revision"]==binding["revision"] else "historical",
            "request_id":str(request_id),"result_revision":op["result_revision"],
            "current_revision":binding["revision"],"outcome":outcome,
            "scene":build(conn,binding,package,"gm",limit,compact=True)}


def detail(conn,binding,package,kind,identity,visibility="gm",offset=0,limit=10):
    """Explicit targeted lookups; player output only for public threads."""
    if binding["verification_required"] is not None:
        raise StateError("verification required")
    short(identity,200)
    if visibility not in ("gm","player") or type(offset) is not int or offset<0 or type(limit) is not int or not 1<=limit<=30:
        raise StateError("invalid detail view")
    if kind=="thread":
        row=conn.execute("""SELECT t.* FROM tycoon.narrative_thread t JOIN tycoon.operation o
            ON o.request_id=t.updated_request WHERE t.id=%s AND o.verified
            AND (%s='gm' OR t.visibility='player')""",(identity,visibility)).fetchone()
        if not row:
            raise StateError("thread not available")
        result={**row,"updated_request":str(row["updated_request"])}
    elif visibility=="gm" and kind=="actor":
        package.require("world")
        actor=package.configuration["world"]["actors"].get(identity)
        if actor is None:
            raise StateError("unknown actor")
        result={"id":identity,"name":actor["name"],"motive":actor["motive"]}
        rows=conn.execute("""SELECT fact_id,belief,provenance FROM tycoon.actor_belief
            WHERE actor_id=%s ORDER BY fact_id OFFSET %s LIMIT %s""",(identity,offset,limit+1)).fetchall()
        result.update(beliefs=rows[:limit],next_offset=offset+limit if len(rows)>limit else None)
        if "progression" in package.capabilities and conn.execute(
            "SELECT 1 FROM tycoon.character WHERE id=%s",(identity,)).fetchone():
            from .progression import view
            result["capabilities"]=view(conn,binding,package,identity)
        else:
            result["capabilities"]=None
    elif visibility=="gm" and kind=="topic":
        content=package.content.get(identity)
        if content is None:
            raise StateError("unknown topic")
        size=limit*200
        result={"topic":identity,"text":content[offset:offset+size],
                "next_offset":offset+size if offset+size<len(content) else None}
    else:
        raise StateError("detail not available")
    return {"revision":binding["revision"],"tick":binding["tick"],"detail":result}
