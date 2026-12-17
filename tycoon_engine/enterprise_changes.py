"""Internal authorized rate and direct equity changes; settle accrued terms first."""
from dataclasses import dataclass
from fractions import Fraction

from .economy import _payload, _text, _positive, currencies
from .enterprise import plan_closes, verify_closes, _ratio
from .persistence import Context, StateError


def ratio(value,*,positive=False,unit=False):
    if not isinstance(value,(str,Fraction)) and type(value) is not int:
        raise StateError("exact ratio required")
    try:
        result=Fraction(value)
    except (ValueError,ZeroDivisionError) as exc:
        raise StateError("invalid ratio") from exc
    if result<0 or (positive and not result) or (unit and result>1):
        raise StateError("ratio outside permitted range")
    return result


@dataclass(frozen=True)
class EquityPurchase:
    context: Context
    enterprise_id: str
    buyer: str
    seller: str
    share: str
    amount_minor: int
    authority_ref: str
    kind="equity_purchase"

    def payload(self):
        return _payload(self,self.kind,enterprise_id=_text(self.enterprise_id),
                        buyer=_text(self.buyer),seller=_text(self.seller),
                        share=str(ratio(self.share,positive=True,unit=True)),
                        amount_minor=str(_positive(self.amount_minor)))


@dataclass(frozen=True)
class RateChange:
    context: Context
    enterprise_id: str
    revenue: str
    cost: str
    distribution: str
    authority_ref: str
    kind="rate_change"

    def payload(self):
        return _payload(self,self.kind,enterprise_id=_text(self.enterprise_id),
                        revenue=str(ratio(self.revenue)),cost=str(ratio(self.cost)),
                        distribution=str(ratio(self.distribution,unit=True)))


def plan(conn,binding,request,package):
    # Close only the affected enterprise. Other enterprises keep their original
    # schedule. Control and management are not changed implicitly by a share sale.
    summary,apply=plan_closes(conn,binding["campaign_id"],request.context.request_id,
                              [binding["tick"]],currencies(package),change=request)
    return binding["tick"],True,{"kind":"enterprise_change","enterprise":summary},apply


def verify_change(conn,binding,op,data):
    summary=op["receipt"]["enterprise"]
    verify_closes(conn,op["request_id"],summary)
    change=summary["change"]
    enterprise_id=data["enterprise_id"]
    row=conn.execute("SELECT * FROM tycoon.enterprise WHERE id=%s",(enterprise_id,)).fetchone()
    if (not row or row["last_tick"]!=binding["tick"] or change["enterprise_id"]!=enterprise_id
        or summary["scope"]["enterprise_id"]!=enterprise_id or change["kind"]!=data["kind"]):
        raise StateError("enterprise change verification failed")
    if data["kind"]=="rate_change":
        rates={k:str(_ratio(row,k)) for k in ("revenue","cost","distribution")}
        if rates!=change["rates_after"] or any(rates[k]!=data[k] for k in rates):
            raise StateError("enterprise rate verification failed")
    else:
        before={k:Fraction(v) for k,v in change["shares_before"].items()}
        share=Fraction(data["share"])
        before[data["seller"]]-=share
        before[data["buyer"]]=before.get(data["buyer"],Fraction())+share
        expected={k:str(v) for k,v in before.items() if v}
        shares={r["holder_account"]:str(_ratio(r,"share")) for r in conn.execute(
            "SELECT * FROM tycoon.equity WHERE enterprise_id=%s",(enterprise_id,)).fetchall()}
        payment=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(op["request_id"],)).fetchone()
        if (shares!=expected or shares!=change["shares_after"] or not payment
            or payment["purpose"]!="equity_purchase" or payment["kind"]!="enterprise"
            or (payment["payer"],payment["recipient"],str(int(payment["amount"])))!=
            (data["buyer"],data["seller"],data["amount_minor"])):
            raise StateError("enterprise ownership verification failed")
