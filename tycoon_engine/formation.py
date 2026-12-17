"""Single-founder fictional enterprise formation.

Initial capital is transferred from existing funds, not issued. Unknown
valuation stays unknown. No implied subsidiary, partner or external business.
"""
from dataclasses import dataclass
from fractions import Fraction
import json

from .persistence import Context,StateError
from .economy import _payload,_text,_positive,_settle,_serial,currencies
from .enterprise_changes import ratio
from .enterprise import _ratio


@dataclass(frozen=True)
class FormEnterprise:
    context: Context
    enterprise_id: str
    founder_account: str
    market_account: str
    manager_id: str
    capital_minor: int
    revenue: str
    cost: str
    distribution: str
    authority_ref: str

    def payload(self):
        return _payload(self,"form_enterprise",enterprise_id=_text(self.enterprise_id),
            founder_account=_text(self.founder_account),market_account=_text(self.market_account),
            manager_id=_text(self.manager_id),capital_minor=str(_positive(self.capital_minor)),
            revenue=str(ratio(self.revenue)),cost=str(ratio(self.cost)),
            distribution=str(ratio(self.distribution,unit=True)))


def terms(conn,binding,data,package):
    package.require("time")
    allowed=currencies(package)
    identity=data["enterprise_id"]
    if len(identity)>120:
        raise StateError("enterprise identity too long")
    cash="enterprise:"+identity
    founder,market=data["founder_account"],data["market_account"]
    accounts={r["id"]:r for r in conn.execute("SELECT * FROM tycoon.account WHERE id=ANY(%s)",
                                              ([founder,market],)).fetchall()}
    if (founder==market or cash in (founder,market) or len(accounts)!=2
        or any(r["kind"]!="ordinary" for r in accounts.values())
        or accounts[founder]["currency"]!=accounts[market]["currency"]
        or accounts[founder]["currency"] not in allowed
        or accounts[founder]["owner_id"]!=accounts[founder]["control_id"]
        or accounts[founder]["control_id"]==accounts[market]["control_id"]
        or identity in {r["owner_id"] for r in accounts.values()}):
        raise StateError("invalid formation accounts")
    if conn.execute("SELECT 1 FROM tycoon.enterprise WHERE cash_account=ANY(%s)",([founder,market],)).fetchone():
        raise StateError("nested enterprise formation not supported")
    currency=accounts[founder]["currency"]
    capital=int(data["capital_minor"])
    time=package.configuration["time"]
    period=time.get("enterprise_period")
    interval=time.get("enterprise_interval_ticks")
    if not isinstance(period,str) or not period.strip():
        raise StateError("enterprise cadence not configured")
    existing=conn.execute("SELECT * FROM tycoon.period WHERE id=%s",(period,)).fetchone()
    if existing is None and (type(interval) is not int or interval<=0 or binding["tick"]+interval>2**63-1):
        raise StateError("enterprise cadence not established")
    # Caller supplies the actual operation identity; never derive it from a label.
    from uuid import UUID
    source=UUID(data["request_id"])
    settlement=dict(id=source,request_id=source,kind="enterprise",currency=currency,
        payer=founder,recipient=cash,amount=capital,purpose="initial_capital",tick=binding["tick"],
        asset_id=None,original_id=None,external=False)
    result={"enterprise_id":identity,"cash_account":cash,"founder_account":founder,
            "market_account":market,"manager_id":data["manager_id"],"mandate_ref":data["authority_ref"],
            "currency":currency,"control_id":accounts[founder]["owner_id"],
            "capital_minor":str(capital),"shares":{founder:"1"},
            "rates":{k:data[k] for k in ("revenue","cost","distribution")},
            "valuation":None,"period_id":period}
    return result,settlement,accounts,existing,interval


def plan(conn,binding,request,package):
    data=json.loads(request.payload())
    result,settlement,accounts,existing,interval=terms(conn,binding,data,package)
    cash=result["cash_account"]
    founder=result["founder_account"]
    identity=result["enterprise_id"]
    if (conn.execute("SELECT 1 FROM tycoon.enterprise WHERE id=%s",(identity,)).fetchone()
        or conn.execute("SELECT 1 FROM tycoon.account WHERE id=%s OR owner_id=%s",(cash,identity)).fetchone()
        or conn.execute("SELECT 1 FROM tycoon.asset WHERE owner_id=%s",(identity,)).fetchone()):
        raise StateError("enterprise identity already in use")
    capital=int(result["capital_minor"])
    before=int(accounts[founder]["balance"])
    if before<capital:
        raise StateError("insufficient funds")
    balances={founder:before-capital,cash:capital}
    created=existing is None
    result["period_created"]=created
    result["next_close_tick"]=binding["tick"]+interval if created else existing["next_tick"]
    result["balances"]={k:str(v) for k,v in balances.items()}
    def apply():
        conn.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
            VALUES (%s,%s,%s,%s,'ordinary')""",(cash,identity,result["control_id"],result["currency"]))
        rates=[Fraction(result["rates"][k]) for k in ("revenue","cost","distribution")]
        conn.execute("""INSERT INTO tycoon.enterprise(id,cash_account,market_account,manager_id,
            mandate_ref,last_tick,revenue_n,revenue_d,cost_n,cost_d,distribution_n,distribution_d)
            VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)""",
            (identity,cash,result["market_account"],result["manager_id"],result["mandate_ref"],
             binding["tick"],*[n for r in rates for n in (r.numerator,r.denominator)]))
        conn.execute("INSERT INTO tycoon.equity VALUES (%s,%s,1,1)",(identity,founder))
        _settle(conn,settlement,balances)
        if created:
            conn.execute("INSERT INTO tycoon.period VALUES (%s,%s,'fixed',%s)",
                         (result["period_id"],result["next_close_tick"],interval))
    return binding["tick"],True,{"kind":"form_enterprise","formation":result},apply


def verify(conn,binding,op,data,package):
    expected,settlement,accounts,period,interval=terms(conn,binding,data,package)
    r=op["receipt"]["formation"]
    if any(r[k]!=v for k,v in expected.items()):
        raise StateError("formation terms verification failed")
    cash=expected["cash_account"]
    founder=expected["founder_account"]
    identity=expected["enterprise_id"]
    account=conn.execute("SELECT * FROM tycoon.account WHERE id=%s",(cash,)).fetchone()
    enterprise=conn.execute("SELECT * FROM tycoon.enterprise WHERE id=%s",(identity,)).fetchone()
    shares=conn.execute("SELECT * FROM tycoon.equity WHERE enterprise_id=%s",(identity,)).fetchall()
    if (not account or (account["owner_id"],account["control_id"],account["currency"],account["kind"])!=
        (identity,expected["control_id"],expected["currency"],"ordinary")
        or not enterprise or any(enterprise[k]!=expected[k] for k in
        ("cash_account","market_account","manager_id","mandate_ref"))
        or enterprise["last_tick"]!=binding["tick"] or enterprise["valuation_currency"] is not None
        or enterprise["revenue_remainder"]!="0" or enterprise["cost_remainder"]!="0"
        or any(str(_ratio(enterprise,k))!=expected["rates"][k] for k in expected["rates"])
        or len(shares)!=1 or shares[0]["holder_account"]!=founder or _ratio(shares[0],"share")!=1):
        raise StateError("formation ownership verification failed")
    rows=conn.execute("SELECT * FROM tycoon.settlement WHERE request_id=%s",(op["request_id"],)).fetchall()
    postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",(op["request_id"],)).fetchall()
    capital=int(expected["capital_minor"])
    balances={founder:int(accounts[founder]["balance"]),cash:int(account["balance"])}
    ledger={row["account_id"]:int(row["total"]) for row in conn.execute("""SELECT account_id,sum(delta) AS total
        FROM tycoon.posting WHERE account_id=ANY(%s) GROUP BY account_id""",([founder,cash],)).fetchall()}
    if ([_serial(row) for row in rows]!=[_serial(settlement)]
        or {row["account_id"]:int(row["delta"]) for row in postings}!={founder:-capital,cash:capital}
        or balances!=ledger or balances[cash]!=capital
        or r["balances"]!={k:str(v) for k,v in balances.items()}):
        raise StateError("formation capitalization verification failed")
    if not period or period["next_tick"]!=r["next_close_tick"] or period["next_tick"]<binding["tick"]:
        raise StateError("formation cadence verification failed")
    if r["period_created"] and (period["cadence"]!="fixed" or period["interval_ticks"]!=interval
        or period["next_tick"]!=binding["tick"]+interval):
        raise StateError("formation cadence verification failed")
