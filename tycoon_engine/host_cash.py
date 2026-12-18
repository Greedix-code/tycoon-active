"""Source-linked recoverable same-currency obligations, without negative cash."""
from uuid import uuid5
from .persistence import StateError,canonical
from .economy import _settle,_serial


def debt(conn,actor,currency,exclude_request=None):
    row=conn.execute("""SELECT COALESCE(sum(posted_minor-gross_minor),0) AS n
        FROM tycoon.system_cash_event WHERE actor_id=%s AND currency=%s
        AND (%s::uuid IS NULL OR request_id<>%s)""",(actor,currency,exclude_request,exclude_request)).fetchone()
    n=int(row["n"])
    if n<0:
        raise StateError("invalid host cash obligation")
    return n


def event(binding,c,source,request_id,tick,kind,gross,prior,available=0):
    if prior<0 or available<0:
        raise StateError("invalid cash obligation input")
    posted=max(0,gross-prior) if gross>=0 else -min(-gross,available)
    after=prior+posted-gross
    settlement=None
    if posted:
        payer,recipient=(c["issuer"],c["account"]) if posted>0 else (c["account"],c["issuer"])
        settlement=dict(id=uuid5(binding["campaign_id"],canonical(["host_cash",str(source)])),
            request_id=request_id,kind="system_credit" if posted>0 else "system_debit",
            currency=c["currency"],payer=payer,recipient=recipient,amount=abs(posted),
            purpose={"daily":"host_daily_dividend","spending":"host_spending_adjustment","award":"host_currency_award"}[kind],
            tick=tick,asset_id=None,original_id=None,external=False)
    row=dict(source_id=source,request_id=request_id,actor_id=c["actor_id"],currency=c["currency"],kind=kind,
             tick=tick,gross_minor=gross,posted_minor=posted,debt_before=prior,debt_after=after,
             settlement_id=settlement["id"] if settlement else None)
    return row,settlement


def plain(row):
    return {**row,**{k:str(row[k]) if row[k] is not None else None for k in ("source_id","request_id","settlement_id")},
            **{k:str(int(row[k])) for k in ("gross_minor","posted_minor","debt_before","debt_after")}}


def apply(conn,row,settlement,balances):
    if settlement:
        p,r,n=settlement["payer"],settlement["recipient"],settlement["amount"]
        balances[p]-=n
        balances[r]+=n
        _settle(conn,settlement,{p:balances[p],r:balances[r]})
    conn.execute("""INSERT INTO tycoon.system_cash_event
        (source_id,request_id,actor_id,currency,kind,tick,gross_minor,posted_minor,debt_before,debt_after,settlement_id)
        VALUES (%(source_id)s,%(request_id)s,%(actor_id)s,%(currency)s,%(kind)s,%(tick)s,
                %(gross_minor)s,%(posted_minor)s,%(debt_before)s,%(debt_after)s,%(settlement_id)s)""",row)


def verify(conn,row,settlement):
    stored=conn.execute("SELECT * FROM tycoon.system_cash_event WHERE source_id=%s",(row["source_id"],)).fetchone()
    if stored!=row:
        raise StateError("host cash obligation verification failed")
    if settlement:
        actual=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(settlement["id"],)).fetchone()
        postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",(settlement["id"],)).fetchall()
        if not actual or _serial(actual)!=_serial(settlement) or {p["account_id"]:int(p["delta"]) for p in postings}!={settlement["payer"]:-settlement["amount"],settlement["recipient"]:settlement["amount"]}:
            raise StateError("host cash posting verification failed")
