"""Atomic purchase followed by a bounded fictional time advance.

The purchase happens at the opening tick. Its settled balance is the input
to subsequent enterprise processing, not a competing account snapshot.
No purchase occurs if the opening boundary already requires a decision.
After purchase, interruption preserves the purchase and only time remains.
"""
from dataclasses import dataclass
import json

from .persistence import Context,StateError
from .economy import Payment,plan as plan_payment,verify_economy
from .time_store import AdvanceTime,plan as plan_time,verify_time,_payload


@dataclass(frozen=True)
class PurchaseAndAdvance:
    context: Context
    payer: str
    recipient: str
    currency: str
    amount_minor: int
    purpose: str
    authority_ref: str
    target: int
    asset_id: str | None = None
    eligibility_ref: str | None = None

    def payment(self):
        return Payment(self.context,"purchase",self.payer,self.recipient,self.currency,
                       self.amount_minor,self.purpose,self.authority_ref,self.asset_id,self.eligibility_ref)

    def advance(self):
        return AdvanceTime(self.context,self.target,self.authority_ref)

    def payload(self):
        payment=json.loads(self.payment().payload())
        self.advance().payload()
        return _payload(self,"purchase_and_advance",target=self.target,
            **{k:payment[k] for k in ("payment_kind","payer","recipient","currency",
                                      "amount_minor","purpose","asset_id","eligibility_ref") if k in payment})


def plan(conn,binding,request,package):
    opening=binding["tick"]
    if request.target<=opening:
        raise StateError("composite purchase requires a future authorized endpoint")
    _,_,payment,apply_payment=plan_payment(conn,binding,request.payment(),package)
    tick,_,time,apply_time=plan_time(conn,binding,request.advance(),package,
                                   opening_balances={**payment["balances"],**payment.get("host_spending",{}).get("balances",{})},
                                   host_projection=payment.get("host_spending"))
    if time["pending"] and tick==opening:
        raise StateError("resolve pending requirement at opening boundary first")
    details={**payment,**time,"kind":"purchase_and_advance",
             "opening_tick":opening,"purchase_completed":True}
    def apply():
        apply_payment()
        apply_time()
    return tick,True,details,apply


def verify(conn,binding,op,data,package):
    receipt=op["receipt"]
    from .persistence import operation_opening_tick
    opening=operation_opening_tick(conn,binding,op)
    if (opening is None or receipt["opening_tick"]!=opening or not receipt["purchase_completed"]
        or data["target"]<=opening or binding["tick"]<=opening
        or receipt["kind"]!="purchase_and_advance"):
        raise StateError("composite opening boundary verification failed")
    verify_time(conn,binding,{**op,"receipt":{**receipt,"kind":"time"}},
                {**data,"kind":"advance_time"},package)
    deltas={r["account_id"]:int(r["delta"]) for r in conn.execute("""SELECT p.account_id,sum(p.delta) AS delta
        FROM tycoon.posting p JOIN tycoon.settlement s ON s.id=p.settlement_id
        WHERE s.request_id=%s AND (s.kind='enterprise' OR s.purpose='host_daily_dividend') GROUP BY p.account_id""",
        (op["request_id"],)).fetchall()}
    verify_economy(conn,{**binding,"tick":opening},op,{**data,"kind":"payment"},
                   package,later_deltas=deltas)
