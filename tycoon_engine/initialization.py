"""Narrow administrative importer; no arbitrary SQL or executable module hooks."""
from datetime import datetime
from uuid import uuid5
from collections.abc import Mapping

from .persistence import StateError
from .economy import currencies, open_account, _text
from .progression import initialize_character, definitions
from .time_activity import Calendar, Period, TimeError
from .time_store import period_handlers, read_state
from .world import config, agenda_terms, tension_terms, integer


def rows(state,key,fields):
    items=state.get(key,())
    if not isinstance(items,tuple):
        raise StateError("initial collection must be an array: "+key)
    for row in items:
        if not isinstance(row,Mapping) or set(row)!=set(fields.split()):
            raise StateError("invalid initial fields: "+key)
        yield row


def populate(conn,campaign_id,package):
    state=package.initial_state
    if not state:
        return
    domains={"characters":"progression","accounts":"economy","openings":"economy",
             "assets":"economy","periods":"time","appointments":"time",
             "agendas":"world","tensions":"world","beliefs":"world"}
    if set(state)-set(domains):
        raise StateError("unsupported initial state collection")
    for key in state:
        package.require(domains[key])
    if "progression" in package.capabilities:
        defs,effects=definitions(package)
        from .activity_progression import methods
        _,configured_methods=methods(package)
    else:
        effects,configured_methods={},{}
    if "time" in package.capabilities:
        cfg=package.configuration["time"]
        calendar=Calendar.from_config(cfg)
        for template in cfg.get("activity_templates",{}).values():
            if ("completion_effect" in template and template["completion_effect"] not in effects
                or "method" in template and template["method"] not in configured_methods):
                raise StateError("invalid pinned activity reference")
    characters=list(rows(state,"characters","id name"))
    if "progression" in package.capabilities:
        profiles=package.configuration["progression"].get("initial_values",{})
        if not isinstance(profiles,Mapping) or set(profiles)-{r["id"] for r in characters}:
            raise StateError("initial profile references unknown character")
    for r in characters:
        initialize_character(conn,package,r["id"],r["name"])
    allowed=currencies(package) if "economy" in package.capabilities else {}
    for r in rows(state,"accounts","id owner_id control_id currency kind"):
        if r["currency"] not in allowed or r["kind"] not in ("ordinary","issuance"):
            raise StateError("invalid initial account")
        conn.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES (%s,%s,%s,%s,%s)",
                     tuple(_text(r[k]) for k in ("id","owner_id","control_id","currency","kind")))
    for r in rows(state,"openings","payer recipient currency amount_minor"):
        open_account(conn,uuid5(campaign_id,"opening:"+r["recipient"]),r["payer"],r["recipient"],r["currency"],r["amount_minor"])
    valuations=package.configuration.get("economy",{}).get("initial_asset_valuations",{})
    assets=list(rows(state,"assets","id owner_id name category"))
    if not isinstance(valuations,Mapping) or set(valuations)-{r["id"] for r in assets}:
        raise StateError("initial valuation references unknown asset")
    for r in assets:
        conn.execute("INSERT INTO tycoon.asset(id,owner_id,name,category) VALUES (%s,%s,%s,%s)",
                     tuple(_text(r[k]) for k in ("id","owner_id","name","category")))
        if r["id"] in valuations:
            v=valuations[r["id"]]
            if (not isinstance(v,Mapping) or set(v)!={"currency","amount_minor","source"}
                or v["currency"] not in allowed or type(v["amount_minor"]) is not int
                or v["amount_minor"]<0):
                raise StateError("invalid initial asset valuation")
            conn.execute("""UPDATE tycoon.asset SET valuation_currency=%s,valuation_minor=%s,
                valuation_tick=0,valuation_source=%s WHERE id=%s""",
                (v["currency"],v["amount_minor"],_text(v["source"]),r["id"]))
    periods=[]
    for r in rows(state,"periods","id next_tick cadence interval_ticks"):
        p=Period(_text(r["id"]),r["next_tick"],r["cadence"],r["interval_ticks"])
        if p.next_tick<=0:
            raise StateError("initial period must follow opening tick")
        calendar.date_at(p.next_tick)
        periods.append(p)
        conn.execute("INSERT INTO tycoon.period VALUES (%s,%s,%s,%s)",(p.id,p.next_tick,p.cadence,p.interval))
    if "time" in package.capabilities:
        if "period_handlers" not in cfg and (periods or "world" in package.capabilities or cfg.get("enterprise_period")):
            raise StateError("initialization requires explicit period handlers")
        period_handlers(package,periods)
        if "world" in package.capabilities and package.configuration["world"]["period"] not in {p.id for p in periods}:
            raise StateError("missing world period")
    for r in rows(state,"appointments","id start_tick end_tick required"):
        calendar.date_at(r["end_tick"])
        conn.execute("INSERT INTO tycoon.appointment VALUES (%s,%s,%s,%s,'upcoming')",
                     (_text(r["id"]),r["start_tick"],r["end_tick"],r["required"]))
    if "time" in package.capabilities:
        from .scene import opening_anchor
        opening_anchor(package)
        read_state(conn,0)
    if "world" in package.capabilities:
        package.require("time")
        world=config(package)
        for r in rows(state,"agendas","id actor_id profile"):
            list(agenda_terms(world,[{**r,"progress":0}]))
            conn.execute("INSERT INTO tycoon.world_agenda(id,actor_id,profile) VALUES (%s,%s,%s)",
                         tuple(_text(r[k]) for k in ("id","actor_id","profile")))
        for r in rows(state,"tensions","id actor_id target_id profile grievance stage"):
            list(tension_terms(world,[r]))
            conn.execute("INSERT INTO tycoon.world_tension(id,actor_id,target_id,profile,grievance,stage) VALUES (%s,%s,%s,%s,%s,%s)",
                         (*(_text(r[k]) for k in ("id","actor_id","target_id","profile")),integer(r["grievance"]),integer(r["stage"])))
        for r in rows(state,"beliefs","actor_id fact_id belief provenance"):
            if r["actor_id"] not in world["actors"]:
                raise StateError("unknown initial belief actor")
            conn.execute("INSERT INTO tycoon.actor_belief VALUES (%s,%s,%s,%s)",
                         tuple(_text(r[k]) for k in ("actor_id","fact_id","belief","provenance")))

    if "system" in package.capabilities:
        from .host import initialize
        initialize(conn,package)
