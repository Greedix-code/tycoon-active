"""Elapsed-day cash, points and undrawn credits, settled by the native time coordinator.

Mission/opportunity generation remains a separate unimplemented gate. No award
classification is selected merely by issuing a daily credit.
"""
from uuid import uuid5
from collections.abc import Mapping

from .persistence import StateError,canonical,operation_opening_tick
from .host import config as host_config,read as host_read,host_accounts
from .economy import _serial
from . import host_cash as cash_domain

PERIOD="system_day"
INTERVAL=1440
PURPOSE="host_daily_dividend"


def config(package):
    c=host_config(package)
    if c is None:
        return None
    d=package.configuration["system"].get("daily")
    if (not isinstance(d,Mapping) or set(d)!={"interval","reference_minor","dividend_u","points"}
        or any(type(v) is not int or v<=0 for v in d.values())
        or d["interval"]!=INTERVAL):
        raise StateError("invalid host daily configuration")
    if package.configuration["time"].get("period_handlers",{}).get(PERIOD)!="host_daily":
        raise StateError("missing host daily period handler")
    return d


def day_index(awakening_tick,tick):
    if tick<awakening_tick:
        raise StateError("host day before awakening")
    return (tick-awakening_tick)//INTERVAL


def rows(binding,c,d,h,request_id,ticks,prior,*,rates_at=None):
    result=[]
    for ordinal,tick in enumerate(ticks):
        rate_state=rates_at(tick) if rates_at else h
        amount=d["reference_minor"]*d["dividend_u"]*int(rate_state["level"])*2**int(rate_state["evolution"])
        day,rem=divmod(tick-h["awakening_tick"],INTERVAL)
        if day<=0 or rem:
            raise StateError("invalid host daily boundary")
        source=uuid5(binding["campaign_id"],canonical(["host_day",c["actor_id"],day]))
        credit=dict(id=uuid5(source,"credit"),actor_id=c["actor_id"],credit_class="standard",
                    source_request=request_id,source_ordinal=ordinal,status="available")
        event,cash=cash_domain.event(binding,c,source,request_id,tick,"daily",amount,prior)
        prior=event["debt_after"]
        record=dict(actor_id=c["actor_id"],day_index=day,tick=tick,request_id=request_id,
                    level=int(rate_state["level"]),evolution=int(rate_state["evolution"]),dividend_minor=amount,
                    points=d["points"],credit_id=credit["id"],settlement_id=cash["id"] if cash else None)
        result.append((record,credit,cash,event))
    return result


def plain(record):
    return {**record,"request_id":str(record["request_id"]),"credit_id":str(record["credit_id"]),
            "settlement_id":str(record["settlement_id"]) if record["settlement_id"] else None,
            **{k:str(int(record[k])) for k in ("level","evolution","dividend_minor","points")}}


def expected_ticks(h,opening,ending):
    if h["status"]!="active":
        return []
    at=h["awakening_tick"]
    first=day_index(at,opening)+1
    last=day_index(at,ending)
    return [at+day*INTERVAL for day in range(first,last+1)]


def plan(conn,binding,package,request_id,ticks,ending,*,projection=None,earned=None):
    d=config(package)
    if d is None:
        if ticks:
            raise StateError("host period without host configuration")
        return None,None,[]
    c=host_config(package)
    h=host_read(conn,package,c["actor_id"])
    if list(ticks)!=expected_ticks(h,binding["tick"],ending):
        raise StateError("host daily cursor does not reconcile")
    if not ticks:
        return None,None,[]
    prior_debt=cash_domain.debt(conn,c["actor_id"],c["currency"])
    from .host_choices import point_balance
    if int(h["sp"])!=point_balance(conn,package,c["actor_id"]):
        raise StateError("host points do not reconcile")
    if projection and "after" in projection:
        h={**h,**{k:int(projection["after"][k]) for k in ("level","evolution","sp")}}
        prior_debt=int(projection["cash"]["debt_after"])
    rates_at=earned.at if earned is not None and earned.rows else None
    if rates_at:
        h={**h,**{k:int(earned.current[k]) for k in ("level","evolution","sp")}}
    entries=rows(binding,c,d,h,request_id,ticks,prior_debt,rates_at=rates_at)
    prior=conn.execute("SELECT count(*) AS n FROM tycoon.system_day WHERE actor_id=%s",(c["actor_id"],)).fetchone()["n"]
    if prior!=entries[0][0]["day_index"]-1:
        raise StateError("missing or repeated host daily accrual")
    sp=int(h["sp"])+len(entries)*d["points"]
    summary={"days":[plain(r) for r,_,_,_ in entries],"points_before":str(int(h["sp"])),
             "points_after":str(sp),"dividend_minor":str(sum(x[0]["dividend_minor"] for x in entries)),
             "paid_minor":str(sum(x[3]["posted_minor"] for x in entries)),
             "cash_events":[cash_domain.plain(x[3]) for x in entries]}
    def apply():
        # Opening purchase (if any) has already settled. Enterprise planner
        # subsequently accounts for these same deposits at their actual ticks.
        balances={k:int(v["balance"]) for k,v in host_accounts(conn,c).items()}
        for r,credit,cash,event in entries:
            cash_domain.apply(conn,event,cash,balances)
            conn.execute("""INSERT INTO tycoon.system_draw_credit
                (id,actor_id,credit_class,source_request,source_ordinal,status)
                VALUES (%(id)s,%(actor_id)s,%(credit_class)s,%(source_request)s,%(source_ordinal)s,%(status)s)""",credit)
            conn.execute("""INSERT INTO tycoon.system_day
                (actor_id,day_index,tick,request_id,level,evolution,dividend_minor,points,credit_id,settlement_id)
                VALUES (%(actor_id)s,%(day_index)s,%(tick)s,%(request_id)s,%(level)s,%(evolution)s,
                        %(dividend_minor)s,%(points)s,%(credit_id)s,%(settlement_id)s)""",r)
        conn.execute("UPDATE tycoon.system_host SET sp=%s WHERE actor_id=%s",(sp,c["actor_id"]))
    # Used by the enterprise planner only for balances belonging to its scope.
    return summary,apply,[(cash["tick"],cash["recipient"],cash["amount"]) for _,_,cash,_ in entries if cash]


def verify(conn,binding,op,package,ticks):
    d=config(package)
    if d is None:
        if ticks or "host_daily" in op["receipt"]:
            raise StateError("unexpected host daily settlement")
        return
    c=host_config(package)
    h=host_read(conn,package,c["actor_id"])
    opening=operation_opening_tick(conn,binding,op)
    if list(ticks)!=expected_ticks(h,opening,binding["tick"]):
        raise StateError("host daily boundary verification failed")
    records=conn.execute("SELECT * FROM tycoon.system_day WHERE request_id=%s ORDER BY day_index",
                         (op["request_id"],)).fetchall()
    actual_cash=conn.execute("SELECT * FROM tycoon.settlement WHERE request_id=%s AND purpose=%s ORDER BY tick",
                             (op["request_id"],PURPOSE)).fetchall()
    if not ticks:
        if records or actual_cash or "host_daily" in op["receipt"]:
            raise StateError("unexpected host daily settlement")
        return
    prior=cash_domain.debt(conn,c["actor_id"],c["currency"],exclude_request=op["request_id"])
    opening_spend=op["receipt"].get("host_spending",{})
    if "cash" in opening_spend:
        prior=int(opening_spend["cash"]["debt_after"])
    earned=conn.execute("""SELECT tick,before_state,after_state FROM tycoon.system_earned_xp
        WHERE request_id=%s ORDER BY ordinal""",(op["request_id"],)).fetchall()
    def rate_at(tick):
        return next((r["after_state"] for r in reversed(earned) if r["tick"]<=tick),earned[0]["before_state"])
    entries=rows(binding,c,d,h,op["request_id"],ticks,prior,rates_at=rate_at if earned else None)
    if ([plain(r) for r in records]!=[plain(r) for r,_,_,_ in entries]
        or [_serial(r) for r in actual_cash]!=[_serial(s) for _,_,s,_ in entries if s]):
        raise StateError("host daily settlement verification failed")
    for r,credit,cash,event in entries:
        stored=conn.execute("SELECT * FROM tycoon.system_draw_credit WHERE id=%s",(credit["id"],)).fetchone()
        if stored!=credit:
            raise StateError("host daily credit verification failed")
        cash_domain.verify(conn,event,cash)
    summary=op["receipt"].get("host_daily",{})
    points=int(h["sp"])
    from .host_choices import point_balance
    if points!=point_balance(conn,package,c["actor_id"]):
        raise StateError("host daily points do not reconcile")
    if (summary!={"days":[plain(r) for r,_,_,_ in entries],"points_before":str(points-len(entries)*d["points"]),
                  "points_after":str(points),"dividend_minor":str(sum(x[0]["dividend_minor"] for x in entries)),
                  "paid_minor":str(sum(x[3]["posted_minor"] for x in entries)),
                  "cash_events":[cash_domain.plain(x[3]) for x in entries]}
        or conn.execute("SELECT count(*) AS n FROM tycoon.system_day WHERE actor_id=%s",(c["actor_id"],)).fetchone()["n"]!=entries[-1][0]["day_index"]):
        raise StateError("host daily points or cursor verification failed")
    period=conn.execute("SELECT * FROM tycoon.period WHERE id=%s",(PERIOD,)).fetchone()
    if not period or period["next_tick"]!=ticks[-1]+INTERVAL or period["interval_ticks"]!=INTERVAL or period["cadence"]!="fixed":
        raise StateError("host daily period verification failed")
    # Independent ledger conservation, including other settlements in this objective.
    for k,a in host_accounts(conn,c).items():
        total=conn.execute("SELECT COALESCE(sum(delta),0) AS n FROM tycoon.posting WHERE account_id=%s",(k,)).fetchone()["n"]
        if a["balance"]!=total:
            raise StateError("host daily balance verification failed")
