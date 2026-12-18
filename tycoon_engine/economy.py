"""Exact, internal fictional settlement service. No real financial accounts.

Core facts only; System eligibility is deliberately not inferred here.
"""
from dataclasses import dataclass
from uuid import UUID

from .persistence import Context, StateError, canonical, _payload


def _text(value):
    if not isinstance(value,str) or not value.strip():
        raise StateError("required settlement text")
    return value


def _positive(value):
    if type(value) is not int or value<=0:
        raise StateError("positive integer minor units required")
    return value


def currencies(package):
    package.require("economy")
    cfg=package.configuration["economy"]
    definitions=cfg.get("currencies",{cfg.get("currency"):cfg.get("precision")})
    if not definitions or any(not isinstance(k,str) or not k or type(v) is not int
                              or not 0<=v<=12 for k,v in definitions.items()):
        raise StateError("invalid currency configuration")
    return definitions


@dataclass(frozen=True)
class Payment:
    context: Context
    kind: str
    payer: str
    recipient: str
    currency: str
    amount_minor: int
    purpose: str
    authority_ref: str
    asset_id: str | None = None
    eligibility_ref: str | None = None

    def payload(self):
        if self.kind not in ("purchase","transfer"):
            raise StateError("unsupported payment kind")
        if self.asset_id is not None:
            _text(self.asset_id)
            if self.kind!="purchase":
                raise StateError("title transfer requires a purchase")
        return _payload(self,"payment",payment_kind=self.kind,payer=_text(self.payer),
                        recipient=_text(self.recipient),currency=_text(self.currency),
                        amount_minor=str(_positive(self.amount_minor)),purpose=_text(self.purpose),
                        asset_id=self.asset_id,
                        **({"eligibility_ref":_text(self.eligibility_ref)} if self.eligibility_ref is not None else {}))


@dataclass(frozen=True)
class Refund:
    context: Context
    original_id: UUID
    amount_minor: int
    authority_ref: str

    def payload(self):
        if not isinstance(self.original_id,UUID):
            raise StateError("invalid original settlement")
        return _payload(self,"refund",original_id=str(self.original_id),
                        amount_minor=str(_positive(self.amount_minor)))


def _accounts(conn,payer,recipient,currency,*,opening=False):
    if payer==recipient:
        raise StateError("same account")
    rows=conn.execute("SELECT * FROM tycoon.account WHERE id=ANY(%s)",([payer,recipient],)).fetchall()
    accounts={r["id"]:r for r in rows}
    if len(accounts)!=2 or any(a["currency"]!=currency for a in accounts.values()):
        raise StateError("unknown account or incompatible currency")
    if opening:
        if accounts[payer]["kind"]!="issuance" or accounts[recipient]["kind"]!="ordinary":
            raise StateError("opening requires explicit issuance account")
    elif any(a["kind"]!="ordinary" for a in accounts.values()):
        raise StateError("issuance is not an ordinary payment")
    return accounts


def _settle(conn,settlement,balances):
    conn.execute("""INSERT INTO tycoon.settlement
        (id,request_id,kind,currency,payer,recipient,amount,purpose,tick,asset_id,original_id,external)
        VALUES (%(id)s,%(request_id)s,%(kind)s,%(currency)s,%(payer)s,%(recipient)s,
                %(amount)s,%(purpose)s,%(tick)s,%(asset_id)s,%(original_id)s,%(external)s)""",settlement)
    payer,recipient,amount=settlement["payer"],settlement["recipient"],settlement["amount"]
    with conn.cursor() as cur:
        cur.executemany("INSERT INTO tycoon.posting VALUES (%s,%s,%s)",
                        [(settlement["id"],payer,-amount),(settlement["id"],recipient,amount)])
        cur.executemany("UPDATE tycoon.account SET balance=%s WHERE id=%s",
                        [(balance,account) for account,balance in balances.items()])


def open_account(conn,source_id,payer,recipient,currency,amount):
    """Explicit opening issuance in an administrative initialization transaction.
    Caller supplies dict-row connection; never exposed as a runtime objective.
    """
    if not isinstance(source_id,UUID):
        raise StateError("invalid opening source")
    _positive(amount)
    a=_accounts(conn,payer,recipient,currency,opening=True)
    if a[recipient]["balance"]!=0 or conn.execute(
        "SELECT 1 FROM tycoon.posting WHERE account_id=%s LIMIT 1",(recipient,)).fetchone():
        raise StateError("account already initialized")
    settlement=dict(id=source_id,request_id=None,kind="opening",currency=currency,
                    payer=payer,recipient=recipient,amount=amount,purpose="initial capitalization",
                    tick=0,asset_id=None,original_id=None,external=False)
    _settle(conn,settlement,{payer:int(a[payer]["balance"])-amount,recipient:amount})


def plan(conn,binding,request,package):
    allowed=currencies(package)
    original_id=None
    asset_id=None
    amount=request.amount_minor
    if isinstance(request,Payment):
        kind,payer,recipient,currency,purpose,asset_id=(request.kind,request.payer,
            request.recipient,request.currency,request.purpose,request.asset_id)
    elif isinstance(request,Refund):
        original_id=request.original_id
        original=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(original_id,)).fetchone()
        if not original or original["kind"]!="purchase":
            raise StateError("refund requires original purchase")
        refunded=conn.execute("SELECT COALESCE(sum(amount),0) AS total FROM tycoon.settlement WHERE original_id=%s",
                              (original_id,)).fetchone()["total"]
        if amount>int(original["amount"])-int(refunded):
            raise StateError("refund exceeds original consideration")
        if original["asset_id"] is not None:
            if refunded or amount!=int(original["amount"]):
                raise StateError("indivisible asset requires a full title return")
            asset_id=original["asset_id"]
            latest=conn.execute("""SELECT s.id FROM tycoon.settlement s
                JOIN tycoon.operation o ON o.request_id=s.request_id
                WHERE s.asset_id=%s ORDER BY o.generation DESC,o.result_revision DESC LIMIT 1""",
                (asset_id,)).fetchone()
            if not latest or latest["id"]!=original_id:
                raise StateError("original acquisition is no longer current title")
        kind,payer,recipient,currency,purpose=("refund",original["recipient"],
            original["payer"],original["currency"],original["purpose"])
    else:
        raise StateError("unsupported settlement")
    if currency not in allowed:
        raise StateError("unsupported currency")
    accounts=_accounts(conn,payer,recipient,currency)
    buyer,seller=accounts[payer],accounts[recipient]
    if int(buyer["balance"])<amount:
        raise StateError("insufficient funds")
    external=buyer["control_id"]!=seller["control_id"]
    if isinstance(request,Refund):
        external=original["external"]
    if asset_id is not None:
        asset=conn.execute("SELECT * FROM tycoon.asset WHERE id=%s",(asset_id,)).fetchone()
        prior_owner=seller["owner_id"]
        if not asset or asset["owner_id"]!=prior_owner:
            raise StateError("seller does not hold title")
        from .host import config as host_config
        if host_config(package) is not None and conn.execute(
            "SELECT 1 FROM tycoon.system_physical_lot WHERE asset_id=%s AND custody<>'world'",(asset_id,)).fetchone():
            raise StateError("retrieve unconsumed physical lot before title transfer")
    balances={payer:int(buyer["balance"])-amount,recipient:int(seller["balance"])+amount}
    source=request.context.request_id
    settlement=dict(id=source,request_id=source,kind=kind,currency=currency,payer=payer,
        recipient=recipient,amount=amount,purpose=purpose,tick=binding["tick"],
        asset_id=asset_id,original_id=original_id,external=external)
    from .spending_benefit import plan as plan_benefit
    benefit,final_balances,benefit_apply=plan_benefit(conn,binding,package,settlement,buyer["owner_id"],balances)
    from .host_spending import plan as plan_host
    host,final_balances,host_apply=plan_host(conn,binding,package,settlement,final_balances,
        getattr(request,"eligibility_ref",None))
    details={"kind":"economy","settlement":_serial(settlement),
             "balances":{k:str(final_balances[k]) for k in balances},
             "title_owner":buyer["owner_id"] if asset_id else None,
             "payer_owner":buyer["owner_id"],"recipient_owner":seller["owner_id"]}
    if benefit is not None:
        details["benefit"]=benefit
    if host is not None:
        details["host_spending"]=host
    def apply():
        _settle(conn,settlement,balances)
        benefit_apply()
        host_apply()
        if asset_id:
            conn.execute("UPDATE tycoon.asset SET owner_id=%s WHERE id=%s",(details["title_owner"],asset_id))
    return binding["tick"],True,details,apply


def _serial(row):
    return {k:(str(v) if isinstance(v,UUID) or k=="amount" else v) for k,v in row.items()}


def verify_economy(conn,binding,op,data,package,*,later_deltas=None):
    r=op["receipt"]
    row=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(op["request_id"],)).fetchone()
    if not row or _serial(row)!=r["settlement"] or row["request_id"]!=op["request_id"]:
        raise StateError("independent economy verification failed")
    payer,recipient,amount=row["payer"],row["recipient"],int(row["amount"])
    postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",
                          (row["id"],)).fetchall()
    if {p["account_id"]:int(p["delta"]) for p in postings}!={payer:-amount,recipient:amount}:
        raise StateError("independent posting verification failed")
    accounts=_accounts(conn,payer,recipient,row["currency"])
    later_deltas=later_deltas or {}
    if ({k:str(int(v["balance"])-later_deltas.get(k,0)) for k,v in accounts.items()}!=r["balances"]
        or accounts[payer]["owner_id"]!=r["payer_owner"]
        or accounts[recipient]["owner_id"]!=r["recipient_owner"]
        or row["tick"]!=binding["tick"] or str(amount)!=data["amount_minor"]):
        raise StateError("independent balance verification failed")
    if data["kind"]=="payment":
        if (row["kind"]!=data["payment_kind"] or any(row[k]!=data[k] for k in
            ("payer","recipient","currency","purpose","asset_id"))
            or row["external"]!=(accounts[payer]["control_id"]!=accounts[recipient]["control_id"])):
            raise StateError("independent payment verification failed")
    else:
        original=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(row["original_id"],)).fetchone()
        total=conn.execute("SELECT sum(amount) AS total FROM tycoon.settlement WHERE original_id=%s",
                           (row["original_id"],)).fetchone()["total"]
        if (not original or row["kind"]!="refund" or str(row["original_id"])!=data["original_id"]
            or (payer,recipient,row["currency"],row["external"])!=(original["recipient"],original["payer"],
                original["currency"],original["external"]) or total>original["amount"]
            or row["asset_id"]!=original["asset_id"]
            or (row["asset_id"] is not None and row["amount"]!=original["amount"])):
            raise StateError("independent refund verification failed")
    if row["asset_id"]:
        asset=conn.execute("SELECT owner_id FROM tycoon.asset WHERE id=%s",(row["asset_id"],)).fetchone()
        if not asset or asset["owner_id"]!=r["title_owner"] or asset["owner_id"]!=accounts[payer]["owner_id"]:
            raise StateError("independent title verification failed")

    from .spending_benefit import verify as verify_benefit
    verify_benefit(conn,binding,op,package,row,accounts[payer]["owner_id"])
    from .host_spending import verify as verify_host
    verify_host(conn,binding,op,data,package,row,later_deltas)


def holdings(conn,package,owner_id):
    allowed=currencies(package)
    cash={}
    for row in conn.execute("""SELECT currency,sum(balance) AS amount FROM tycoon.account
        WHERE owner_id=%s AND kind='ordinary' GROUP BY currency ORDER BY currency""",(owner_id,)).fetchall():
        if row["currency"] not in allowed:
            raise StateError("unknown holding currency")
        cash[row["currency"]]=str(int(row["amount"]))
    values={}
    unknown=0
    from .host import config as host_config
    live_lots=(" AND NOT EXISTS (SELECT 1 FROM tycoon.system_physical_lot l WHERE l.asset_id=asset.id AND l.quantity=0)"
               if host_config(package) is not None else "")
    for row in conn.execute("""SELECT valuation_currency,COALESCE(sum(valuation_minor),0) AS amount,
        count(*) AS count FROM tycoon.asset WHERE owner_id=%s"""+live_lots+" GROUP BY valuation_currency",(owner_id,)).fetchall():
        if row["valuation_currency"] is None:
            unknown=row["count"]
        else:
            if row["valuation_currency"] not in allowed:
                raise StateError("unknown valuation currency")
            values[row["valuation_currency"]]=str(int(row["amount"]))
    return {"owner_id":owner_id,"cash_minor":cash,"known_asset_value_minor":values,
            "unknown_valuation_count":unknown,"valuation_complete":unknown==0}


@dataclass(frozen=True)
class RegisterEconomicEntity:
    context: Context
    entity_type: str
    entity_id: str
    owner_id: str
    name: str
    category: str
    authority_ref: str
    currency: str | None = None
    control_id: str | None = None

    def payload(self):
        return _payload(self,"register_economic_entity",entity_type=self.entity_type,
            entity_id=_text(self.entity_id),owner_id=_text(self.owner_id),name=_text(self.name),
            category=_text(self.category),currency=self.currency,control_id=self.control_id)


def entity_terms(package,data):
    allowed=currencies(package)
    kind=data["entity_type"]
    row=dict(id=_text(data["entity_id"]),owner_id=_text(data["owner_id"]))
    if kind=="account":
        if data["currency"] not in allowed or data["category"]!="ordinary":
            raise StateError("invalid ordinary account binding")
        row.update(control_id=_text(data["control_id"]),currency=data["currency"],kind="ordinary",balance="0")
    elif kind=="asset":
        if data["currency"] is not None or data["control_id"] is not None:
            raise StateError("asset registration does not establish valuation or account control")
        row.update(name=_text(data["name"]),category=_text(data["category"]),
            valuation_currency=None,valuation_minor=None,valuation_tick=None,valuation_source=None)
    else:
        raise StateError("unknown economic entity type")
    return kind,row


def entity_query(kind):
    return ("SELECT * FROM tycoon.account WHERE id=%s" if kind=="account"
            else "SELECT * FROM tycoon.asset WHERE id=%s")


def plan_entity(conn,binding,request,package):
    import json
    kind,row=entity_terms(package,json.loads(request.payload()))
    if conn.execute(entity_query(kind),(row["id"],)).fetchone():
        raise StateError("economic entity already registered")
    def apply():
        if kind=="account":
            conn.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                VALUES (%(id)s,%(owner_id)s,%(control_id)s,%(currency)s,%(kind)s)""",row)
        else:
            conn.execute("""INSERT INTO tycoon.asset(id,owner_id,name,category)
                VALUES (%(id)s,%(owner_id)s,%(name)s,%(category)s)""",row)
    return binding["tick"],True,{"kind":"register_economic_entity","entity_type":kind,"entity":row},apply


def verify_entity(conn,binding,op,data,package):
    kind,row=entity_terms(package,data)
    actual=conn.execute(entity_query(kind),(row["id"],)).fetchone()
    if actual and kind=="account":
        actual={**actual,"balance":str(int(actual["balance"]))}
    if actual!=row or op["receipt"].get("entity")!=row or op["receipt"].get("entity_type")!=kind:
        raise StateError("economic entity verification failed")
