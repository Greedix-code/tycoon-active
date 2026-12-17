"""Atomic fictional currency exchange using the authoritative commerce ledger.

A GM supplies the actual accepted, single-use quote and authority reference.
No rate lookup, invented reserve, implicit exchange, or System spending on
the principal. A quoted fee is withheld from the output and recorded explicitly.
"""
from dataclasses import dataclass
from fractions import Fraction
from uuid import uuid5

from .persistence import Context,StateError,canonical,_payload
from .economy import currencies,_text,_positive,_accounts,_serial,_settle


def ratio(value):
    if type(value) is not int and not isinstance(value,str):
        raise StateError("exact exchange ratio required")
    try:
        q=Fraction(value)
    except (ValueError,ZeroDivisionError) as exc:
        raise StateError("invalid exchange ratio") from exc
    if q<=0:
        raise StateError("exchange ratio must be positive")
    return q


def nonnegative(value):
    if type(value) is not int or value<0:
        raise StateError("nonnegative integer minor units required")
    return value


def quote_ref(value):
    if not isinstance(value,str) or not value.strip() or len(value)>120:
        raise StateError("invalid exchange quote reference")
    return value


def quote_amounts(amount,rate,fee,minimum):
    gross=(_positive(amount)*ratio(rate)).__floor__()
    fee=nonnegative(fee)
    minimum=nonnegative(minimum)
    net=gross-fee
    if net<=0 or net<minimum:
        raise StateError("exchange output below accepted minimum")
    return gross,net


@dataclass(frozen=True)
class Exchange:
    context: Context
    customer_from: str
    dealer_from: str
    dealer_to: str
    customer_to: str
    from_currency: str
    to_currency: str
    amount_minor: int
    rate: str
    fee_minor: int
    minimum_minor: int
    quote_ref: str
    expires_tick: int
    authority_ref: str

    def payload(self):
        if type(self.expires_tick) is not int or not 0<=self.expires_tick<=2**63-1:
            raise StateError("invalid quote expiry")
        quote_amounts(self.amount_minor,self.rate,self.fee_minor,self.minimum_minor)
        return _payload(self,"exchange",customer_from=_text(self.customer_from),
            dealer_from=_text(self.dealer_from),dealer_to=_text(self.dealer_to),
            customer_to=_text(self.customer_to),from_currency=_text(self.from_currency),
            to_currency=_text(self.to_currency),amount_minor=str(self.amount_minor),
            rate=str(ratio(self.rate)),fee_minor=str(self.fee_minor),
            minimum_minor=str(self.minimum_minor),quote_ref=quote_ref(self.quote_ref),
            expires_tick=self.expires_tick)


def terms(conn,package,data):
    a,b=data["from_currency"],data["to_currency"]
    allowed=currencies(package)
    if a==b or a not in allowed or b not in allowed:
        raise StateError("exchange requires two supported distinct currencies")
    cf,df,dt,ct=(data[k] for k in ("customer_from","dealer_from","dealer_to","customer_to"))
    if len({cf,df,dt,ct})!=4:
        raise StateError("exchange requires four distinct currency accounts")
    accounts={**_accounts(conn,cf,df,a),**_accounts(conn,dt,ct,b)}
    def ownership(k):
        return accounts[k]["owner_id"],accounts[k]["control_id"]
    if ownership(cf)!=ownership(ct) or ownership(df)!=ownership(dt):
        raise StateError("exchange account ownership mismatch")
    if ownership(cf)[0]==ownership(df)[0] or ownership(cf)[1]==ownership(df)[1]:
        raise StateError("exchange counterparty must be independent")
    return accounts


def legs(binding,request_id,data,tick):
    amount=int(data["amount_minor"])
    gross,net=quote_amounts(amount,data["rate"],int(data["fee_minor"]),int(data["minimum_minor"]))
    purpose="fx:"+quote_ref(data["quote_ref"])
    rows=[]
    for label,currency,payer,recipient,value in (
        ("input",data["from_currency"],data["customer_from"],data["dealer_from"],amount),
        ("output",data["to_currency"],data["dealer_to"],data["customer_to"],net)):
        rows.append(dict(id=uuid5(binding["campaign_id"],canonical(["exchange",str(request_id),label])),
            request_id=request_id,kind="transfer",currency=currency,payer=payer,recipient=recipient,
            amount=value,purpose=purpose,tick=tick,asset_id=None,original_id=None,external=True))
    return rows,gross,net


def exchange_summary(data,gross,net):
    return {"quote_ref":data["quote_ref"],"rate":data["rate"],"from_currency":data["from_currency"],
        "to_currency":data["to_currency"],"input_minor":data["amount_minor"],
        "gross_output_minor":str(gross),"fee_minor":data["fee_minor"],"received_minor":str(net),
        "expires_tick":data["expires_tick"]}


def plan(conn,binding,request,package):
    import json
    data=json.loads(request.payload())
    if binding["tick"]>data["expires_tick"]:
        raise StateError("exchange quote expired")
    accounts=terms(conn,package,data)
    rows,gross,net=legs(binding,request.context.request_id,data,binding["tick"])
    if conn.execute("SELECT 1 FROM tycoon.settlement WHERE purpose=%s AND kind='transfer' LIMIT 1",
                    (rows[0]["purpose"],)).fetchone():
        raise StateError("exchange quote already consumed")
    balances={key:int(row["balance"]) for key,row in accounts.items()}
    for row in rows:
        payer,recipient,amount=row["payer"],row["recipient"],row["amount"]
        if balances[payer]<amount:
            raise StateError("insufficient exchange funds or counterparty reserves")
        balances[payer]-=amount
        balances[recipient]+=amount
    details={"kind":"exchange","exchange":exchange_summary(data,gross,net),
             "settlements":[_serial(r) for r in rows],
             "balances":{k:str(v) for k,v in balances.items()}}
    def apply():
        for row in rows:
            _settle(conn,row,{key:balances[key] for key in (row["payer"],row["recipient"])})
    return binding["tick"],True,details,apply


def verify(conn,binding,op,data,package):
    accounts=terms(conn,package,data)
    rows,gross,net=legs(binding,op["request_id"],data,binding["tick"])
    receipt=op["receipt"]
    if binding["tick"]>data["expires_tick"] or receipt["exchange"]!=exchange_summary(data,gross,net):
        raise StateError("exchange quote verification failed")
    actual=conn.execute("SELECT * FROM tycoon.settlement WHERE request_id=%s",
                        (op["request_id"],)).fetchall()
    expected={str(row["id"]):_serial(row) for row in rows}
    if ({str(row["id"]):_serial(row) for row in actual}!=expected
        or receipt["settlements"]!=[_serial(row) for row in rows]):
        raise StateError("exchange leg verification failed")
    for row in rows:
        postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",
                              (row["id"],)).fetchall()
        if {p["account_id"]:int(p["delta"]) for p in postings}!={row["payer"]:-row["amount"],row["recipient"]:row["amount"]}:
            raise StateError("exchange posting verification failed")
    if receipt["balances"]!={key:str(int(row["balance"])) for key,row in accounts.items()}:
        raise StateError("exchange balance verification failed")
    # The entire accepted quote is consumed by these two legs only.
    used=conn.execute("SELECT count(*) AS n FROM tycoon.settlement WHERE purpose=%s AND kind='transfer'",
                      (rows[0]["purpose"],)).fetchone()["n"]
    if used!=2:
        raise StateError("exchange quote provenance verification failed")
