"""Aggregate fictional business closes using exact arithmetic.

Only previously recorded rates, mandates and equity terms are used. No external
data, real payments, automatic borrowing, or invented valuation.
"""
from collections import defaultdict
from fractions import Fraction
from uuid import UUID, uuid5

from .persistence import StateError, canonical, digest


def _ratio(row,prefix):
    return Fraction(int(row[prefix+"_n"]),int(row[prefix+"_d"]))


def _whole(rate,elapsed,remainder):
    exact=rate*elapsed+Fraction(remainder)
    whole=exact.numerator//exact.denominator
    return whole,str(exact-whole)


def _plain(row):
    return {k:(str(v) if isinstance(v,UUID) else v) for k,v in row.items()}


def _fingerprint(closes,settlements,postings,balances,cursors,obligations=()):
    return digest(canonical({
        "closes":sorted(closes,key=lambda x:(x["enterprise_id"],x["end_tick"])),
        "settlements":sorted(settlements,key=lambda x:x["id"]),
        "postings":sorted(postings,key=lambda x:(x["settlement_id"],x["account_id"])),
        "balances":balances,"cursors":cursors,
        "obligations":sorted(obligations,key=lambda x:(x["obligation_id"],x["end_tick"])),
    }))


def plan_closes(conn,campaign_id,request_id,ticks,allowed,*,change=None,opening_balances=None,scheduled_credits=(),due_obligations=()):
    """Plan every enterprise in one objective. Unsupported funding fails closed.

    Each close is a real balanced fictional settlement, not a forecast.
    Cursor terms are fixed until an authorized rate/ownership change exists.
    """
    if change is None:
        enterprises=conn.execute("SELECT * FROM tycoon.enterprise ORDER BY id").fetchall()
    else:
        enterprises=conn.execute("SELECT * FROM tycoon.enterprise WHERE id=%s",(change.enterprise_id,)).fetchall()
    if change is not None and len(enterprises)!=1:
        raise StateError("unknown enterprise")
    from .obligations import PREFIX,close_terms,accounts as obligation_accounts
    due_by_tick=defaultdict(list)
    for tick,source in due_obligations:
        if not source.startswith(PREFIX):
            raise StateError("invalid obligation period source")
        key=source[len(PREFIX):]
        if key in due_by_tick[tick]:
            raise StateError("duplicate obligation period")
        due_by_tick[tick].append(key)
    obligation_ids=sorted({key for v in due_by_tick.values() for key in v})
    obligations={r["id"]:r for r in conn.execute("SELECT * FROM tycoon.obligation WHERE id=ANY(%s)",(obligation_ids,)).fetchall()}
    if len(obligations)!=len(obligation_ids) or any(not r["active"] or r["currency"] not in allowed for r in obligations.values()):
        raise StateError("unknown or inactive obligation period")
    for r in obligations.values():
        obligation_accounts(conn,r["payer"],r["recipient"],r["currency"])
    selected={e["id"] for e in enterprises}
    shares=defaultdict(list)
    for row in conn.execute("SELECT * FROM tycoon.equity WHERE enterprise_id=ANY(%s) ORDER BY enterprise_id,holder_account",(sorted(selected),)).fetchall():
        shares[row["enterprise_id"]].append((row["holder_account"],_ratio(row,"share")))
    ids=sorted({r[k] for r in enterprises for k in ("cash_account","market_account")}
               | {account for entries in shares.values() for account,_ in entries}
               | {r[k] for r in obligations.values() for k in ("payer","recipient")})
    if change is not None and change.kind=="equity_purchase":
        ids=sorted(set(ids)|{change.buyer,change.seller})
    accounts={r["id"]:r for r in conn.execute(
        "SELECT * FROM tycoon.account WHERE id=ANY(%s)",(ids,)).fetchall()}
    if opening_balances is not None:
        accounts={k:{**r,"balance":int(opening_balances[k])} if k in opening_balances else r
                  for k,r in accounts.items()}
    balances={k:int(r["balance"]) for k,r in accounts.items()}
    if len(accounts)!=len(ids):
        raise StateError("enterprise account missing")
    closes,settlements,postings=[],[],[]
    obligation_closes=[]
    cursors={}
    totals=defaultdict(lambda:{"revenue":"0","costs":"0","distributed":"0"})
    # Enterprise cash accounts cannot act as another enterprise's market or
    # dividend destination in this slice: intercompany dependencies need explicit rules.
    enterprise_cash={r["cash_account"] for r in enterprises} if change is None else {
        r["cash_account"] for r in conn.execute("SELECT cash_account FROM tycoon.enterprise WHERE cash_account=ANY(%s)",(ids,)).fetchall()}
    rates={e["id"]:tuple(_ratio(e,k) for k in ("revenue","cost","distribution")) for e in enterprises}
    for e in enterprises:
        cash,market=e["cash_account"],e["market_account"]
        holders=shares[e["id"]]
        currency=accounts[cash]["currency"]
        if (not e["mandate_ref"].strip() or not e["manager_id"].strip()
            or currency not in allowed or market in enterprise_cash
            or any(h in enterprise_cash or h==market for h,_ in holders)
            or not holders or sum((s for _,s in holders),Fraction())!=1
            or any(accounts[k]["currency"]!=currency or accounts[k]["kind"]!="ordinary"
                   for k in [cash,market,*[h for h,_ in holders]])):
            raise StateError("invalid enterprise mandate, accounts or equity")
        cursors[e["id"]]={"last_tick":e["last_tick"],
                           "revenue_remainder":e["revenue_remainder"],
                           "cost_remainder":e["cost_remainder"]}
        if any(not 0<=Fraction(cursors[e["id"]][k])<1 for k in ("revenue_remainder","cost_remainder")):
            raise StateError("invalid accrual remainder")

    def transfer(e,tick,leg,payer,recipient,amount,*,obligation=None):
        if not amount:
            return
        if balances[payer]<amount:
            raise StateError("unfunded enterprise settlement: "+e["id"])
        source=(str(uuid5(campaign_id,canonical(["obligation",obligation,tick,"due"])))
                if obligation else str(request_id if leg=="equity_purchase"
                else uuid5(campaign_id,canonical(["enterprise",e["id"],tick,leg,payer,recipient]))))
        balances[payer]-=amount
        balances[recipient]+=amount
        settlements.append({"id":source,"request_id":str(request_id),
            "kind":"transfer" if obligation else "enterprise",
            "currency":accounts[payer]["currency"],"payer":payer,"recipient":recipient,
            "amount":str(amount),"purpose":PREFIX+obligation if obligation else leg,
            "tick":tick,"asset_id":None,"original_id":None,
            "external":accounts[payer]["control_id"]!=accounts[recipient]["control_id"]})
        postings.extend([{"settlement_id":source,"account_id":payer,"delta":str(-amount)},
                         {"settlement_id":source,"account_id":recipient,"delta":str(amount)}])

    # Credits from an independent domain are applied to the same projected
    # account balances at their real boundaries. Same-tick closes precede credits.
    from collections import deque
    deposits=deque(sorted((t,k,v) for t,k,v in scheduled_credits if k in balances))
    credit_totals=defaultdict(int)
    def deposit_until(tick=None):
        while deposits and (tick is None or deposits[0][0]<tick):
            _,account,value=deposits.popleft()
            balances[account]+=value
            credit_totals[account]+=value
    def due_order(keys):
        # If wages enter an account that owes rent at the same tick, settle
        # the incoming contractual leg first. Cycles fall back to stable order.
        remaining=set(keys)
        dependencies={k:{other for other in keys if other!=k
                         and obligations[other]["recipient"]==obligations[k]["payer"]}
                      for k in keys}
        ordered=[]
        while remaining:
            ready=sorted(k for k in remaining if not dependencies[k].intersection(remaining))
            selected=(ready or sorted(remaining))[0]
            ordered.append(selected)
            remaining.remove(selected)
        return ordered

    for tick in sorted(set(ticks)|set(due_by_tick)):
        deposit_until(tick)
        for e in (enterprises if tick in ticks else ()):
            cursor=cursors[e["id"]]
            start=cursor["last_tick"]
            if start>tick:
                raise StateError("enterprise cursor exceeds close boundary")
            if start==tick:
                continue
            revenue_rate,cost_rate,distribution_rate=rates[e["id"]]
            revenue,rr=_whole(revenue_rate,tick-start,cursor["revenue_remainder"])
            costs,cr=_whole(cost_rate,tick-start,cursor["cost_remainder"])
            cash,market=e["cash_account"],e["market_account"]
            transfer(e,tick,"revenue",market,cash,revenue)
            transfer(e,tick,"costs",cash,market,costs)
            distributable=Fraction(max(0,revenue-costs))*distribution_rate
            distributed=0
            if distributable:
                for holder,share in shares[e["id"]]:
                    exact=distributable*share
                    payout=exact.numerator//exact.denominator
                    transfer(e,tick,"distribution",cash,holder,payout)
                    distributed+=payout
            cursor.update(last_tick=tick,revenue_remainder=rr,cost_remainder=cr)
            closes.append({"enterprise_id":e["id"],"start_tick":start,"end_tick":tick,
                           "request_id":str(request_id),"revenue":str(revenue),
                           "costs":str(costs),"distributed":str(distributed)})
            total=totals[accounts[cash]["currency"]]
            for k,v in (("revenue",revenue),("costs",costs),("distributed",distributed)):
                total[k]=str(int(total[k])+v)
        for key in due_order(due_by_tick.get(tick,())):
            r=obligations[key]
            previous=[x for x in obligation_closes if x["obligation_id"]==key]
            start=previous[-1]["end_tick"] if previous else r["last_tick"]
            if start+r["interval_ticks"]!=tick:
                raise StateError("obligation period cursor mismatch")
            current={**r,"last_tick":start}
            if previous:
                current["remainder"]=previous[-1]["remainder"]
                current["arrears"]=int(previous[-1]["arrears_after_minor"])
            close=close_terms(current,tick,balances[r["payer"]])
            amount=int(close["paid_minor"])
            if amount:
                transfer({"id":key},tick,"obligation",r["payer"],r["recipient"],amount,obligation=key)
            obligation_closes.append(close)
    deposit_until()
    obligation_closes.sort(key=lambda c:(c["end_tick"],c["obligation_id"]))
    change_result=None
    if change is not None:
        e=enterprises[0]
        tick=ticks[0]
        if change.kind=="equity_purchase":
            old=dict(shares[e["id"]])
            share=Fraction(change.share)
            cash,market=e["cash_account"],e["market_account"]
            if (change.buyer==change.seller or change.seller not in old or share>old[change.seller]
                or any(k in enterprise_cash or k==market for k in (change.buyer,change.seller))
                or any(accounts[k]["kind"]!="ordinary" or accounts[k]["currency"]!=accounts[cash]["currency"]
                       for k in (change.buyer,change.seller))):
                raise StateError("invalid equity acquisition")
            if int(accounts[change.buyer]["balance"])<change.amount_minor:
                raise StateError("insufficient acquisition funds")
            transfer(e,tick,"equity_purchase",change.buyer,change.seller,change.amount_minor)
            new=old.copy()
            new[change.seller]-=share
            new[change.buyer]=new.get(change.buyer,Fraction())+share
            new={k:v for k,v in new.items() if v}
            change_result={"kind":"equity_purchase","enterprise_id":e["id"],
                           "shares_before":{k:str(v) for k,v in old.items()},
                           "shares_after":{k:str(v) for k,v in new.items()},
                           "price_minor":str(change.amount_minor)}
        else:
            change_result={"kind":"rate_change","enterprise_id":e["id"],
                           "rates_before":{k:str(_ratio(e,k)) for k in ("revenue","cost","distribution")},
                           "rates_after":{k:str(Fraction(getattr(change,k))) for k in ("revenue","cost","distribution")}}
    balances={k:str(v) for k,v in balances.items()}
    summary={"count":len(closes),"totals_minor":dict(totals),
             "digest":_fingerprint(closes,settlements,postings,balances,cursors,obligation_closes)}
    if obligation_closes:
        summary["obligations"]=obligation_closes
    if change_result is not None:
        summary["change"]=change_result
        summary["scope"]={"enterprise_id":change.enterprise_id,"account_ids":ids}
    def apply():
        # SQL batches use typed parameters. No per-enterprise MCP calls.
        with conn.cursor() as cur:
            if settlements:
                cur.executemany("""INSERT INTO tycoon.settlement
                  (id,request_id,kind,currency,payer,recipient,amount,purpose,tick,asset_id,original_id,external)
                  VALUES (%(id)s,%(request_id)s,%(kind)s,%(currency)s,%(payer)s,%(recipient)s,
                    %(amount)s,%(purpose)s,%(tick)s,%(asset_id)s,%(original_id)s,%(external)s)""",
                    [{**s,"id":UUID(s["id"]),"request_id":request_id,"amount":int(s["amount"])} for s in settlements])
                cur.executemany("INSERT INTO tycoon.posting VALUES (%s,%s,%s)",
                    [(UUID(p["settlement_id"]),p["account_id"],int(p["delta"])) for p in postings])
                cur.executemany("UPDATE tycoon.account SET balance=%s WHERE id=%s",
                    [(int(v),k) for k,v in balances.items() if int(v)!=int(accounts[k]["balance"])+credit_totals[k]])
            if closes:
                cur.executemany("""INSERT INTO tycoon.enterprise_close
                    (enterprise_id,start_tick,end_tick,request_id,revenue,costs,distributed)
                    VALUES (%(enterprise_id)s,%(start_tick)s,%(end_tick)s,%(request_id)s,
                            %(revenue)s,%(costs)s,%(distributed)s)""",
                    [{**r,"request_id":request_id,**{k:int(r[k]) for k in ("revenue","costs","distributed")}} for r in closes])
                cur.executemany("""UPDATE tycoon.enterprise SET last_tick=%s,
                    revenue_remainder=%s,cost_remainder=%s WHERE id=%s""",
                    [(r["last_tick"],r["revenue_remainder"],r["cost_remainder"],k) for k,r in cursors.items()])
        if obligation_closes:
            from .obligations import insert_close,update_cursor
            for close in obligation_closes:
                insert_close(conn,close,request_id)
            for key in obligation_ids:
                last=next(c for c in reversed(obligation_closes) if c["obligation_id"]==key)
                update_cursor(conn,last)
        if change_result is not None:
            if change.kind=="equity_purchase":
                conn.execute("DELETE FROM tycoon.equity WHERE enterprise_id=%s",(change.enterprise_id,))
                with conn.cursor() as cur:
                    cur.executemany("INSERT INTO tycoon.equity VALUES (%s,%s,%s,%s)",
                        [(change.enterprise_id,k,v.numerator,v.denominator) for k,v in new.items()])
            else:
                rates=[Fraction(getattr(change,k)) for k in ("revenue","cost","distribution")]
                conn.execute("""UPDATE tycoon.enterprise SET revenue_n=%s,revenue_d=%s,
                    cost_n=%s,cost_d=%s,distribution_n=%s,distribution_d=%s WHERE id=%s""",
                    (*[x for v in rates for x in (v.numerator,v.denominator)],change.enterprise_id))
    return summary,apply


def verify_closes(conn,request_id,summary):
    closes=[]
    totals=defaultdict(lambda:{"revenue":"0","costs":"0","distributed":"0"})
    for r in conn.execute("SELECT * FROM tycoon.enterprise_close WHERE request_id=%s",(request_id,)).fetchall():
        closes.append({**_plain(r),**{k:str(int(r[k])) for k in ("revenue","costs","distributed")}})
    settlements=[]
    for r in conn.execute("SELECT * FROM tycoon.settlement WHERE request_id=%s AND (kind='enterprise' OR (kind='transfer' AND purpose LIKE 'obligation:%%'))",(request_id,)).fetchall():
        settlements.append({**_plain(r),"amount":str(int(r["amount"]))})
    postings=[]
    for r in conn.execute("""SELECT p.* FROM tycoon.posting p JOIN tycoon.settlement s ON s.id=p.settlement_id
        WHERE s.request_id=%s AND (s.kind='enterprise' OR (s.kind='transfer' AND s.purpose LIKE 'obligation:%%'))""",(request_id,)).fetchall():
        postings.append({**_plain(r),"delta":str(int(r["delta"]))})
    expected=[]
    for s in settlements:
        expected.extend([{"settlement_id":s["id"],"account_id":s["payer"],"delta":str(-int(s["amount"]))},
                         {"settlement_id":s["id"],"account_id":s["recipient"],"delta":s["amount"]}])
    key=lambda x:(x["settlement_id"],x["account_id"])
    if sorted(postings,key=key)!=sorted(expected,key=key):
        raise StateError("enterprise posting verification failed")
    cursors={}
    currency_by_enterprise={}
    ids=set()
    scope=summary.get("scope")
    query="""SELECT e.id,e.last_tick,e.revenue_remainder,e.cost_remainder,
         e.cash_account,e.market_account,a.currency FROM tycoon.enterprise e
         JOIN tycoon.account a ON a.id=e.cash_account"""
    for r in conn.execute(query if scope is None else query+" WHERE e.id=%s",
                          () if scope is None else (scope["enterprise_id"],)).fetchall():
        cursors[r["id"]]={k:r[k] for k in ("last_tick","revenue_remainder","cost_remainder")}
        ids.update((r["cash_account"],r["market_account"]))
        currency_by_enterprise[r["id"]]=r["currency"]
    if scope is None:
        ids.update(r["holder_account"] for r in conn.execute("SELECT holder_account FROM tycoon.equity").fetchall())
    else:
        ids.update(scope["account_ids"])
    obligation_closes=[]
    for r in conn.execute("""SELECT c.*,o.payer,o.recipient FROM tycoon.obligation_close c
        JOIN tycoon.obligation o ON o.id=c.obligation_id
        WHERE c.request_id=%s AND NOT c.final ORDER BY c.end_tick,c.obligation_id""",(request_id,)).fetchall():
        ids.update((r["payer"],r["recipient"]))
        obligation_closes.append({k:(str(r[k]) if k.endswith("_minor") else r[k]) for k in
            ("obligation_id","start_tick","end_tick","charge_minor","paid_minor",
             "arrears_before_minor","arrears_after_minor","remainder")})
    balances={r["id"]:str(int(r["balance"])) for r in conn.execute(
        "SELECT id,balance FROM tycoon.account WHERE id=ANY(%s)",(sorted(ids),)).fetchall()}
    for r in closes:
        total=totals[currency_by_enterprise[r["enterprise_id"]]]
        for k in ("revenue","costs","distributed"):
            total[k]=str(int(total[k])+int(r[k]))
    if (summary["count"]!=len(closes) or summary["totals_minor"]!=dict(totals)
        or summary.get("obligations",[])!=obligation_closes
        or summary["digest"]!=_fingerprint(closes,settlements,postings,balances,cursors,obligation_closes)):
        raise StateError("independent enterprise verification failed")
