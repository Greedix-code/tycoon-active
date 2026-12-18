"""Sparse recurring contractual transfers using the existing clock and ledger."""
from dataclasses import dataclass
from fractions import Fraction
from uuid import UUID, uuid5

from .persistence import StateError, _payload, canonical
from .economy import _text, _settle, _serial, currencies

PREFIX = "obligation:"


@dataclass(frozen=True)
class RegisterObligation:
    context: object
    obligation_id: str
    payer: str
    recipient: str
    currency: str
    amount_minor: int
    interval_ticks: int
    terms: str
    authority_ref: str

    def payload(self):
        key = _text(self.obligation_id)
        if len(key) > 100 or ":" in key or type(self.amount_minor) is not int or self.amount_minor <= 0:
            raise StateError("invalid obligation identity or amount")
        if type(self.interval_ticks) is not int or not 1 <= self.interval_ticks <= 2**40:
            raise StateError("invalid obligation cadence")
        return _payload(self, "register_obligation", obligation_id=key,
            payer=_text(self.payer), recipient=_text(self.recipient),
            currency=_text(self.currency), amount_minor=str(self.amount_minor),
            interval_ticks=self.interval_ticks, terms=_text(self.terms))


@dataclass(frozen=True)
class EndObligation:
    context: object
    obligation_id: str
    reason: str
    authority_ref: str

    def payload(self):
        return _payload(self, "end_obligation", obligation_id=_text(self.obligation_id),
                        reason=_text(self.reason))


def accounts(conn, payer, recipient, currency):
    if payer == recipient:
        raise StateError("obligation requires separate accounts")
    rows = {r["id"]: r for r in conn.execute(
        "SELECT * FROM tycoon.account WHERE id=ANY(%s)", ([payer, recipient],)).fetchall()}
    if len(rows) != 2 or any(r["kind"] != "ordinary" or r["currency"] != currency for r in rows.values()):
        raise StateError("obligation requires compatible ordinary accounts")
    return rows


def close_terms(row, tick, balance):
    if tick < row["last_tick"] or balance < 0:
        raise StateError("invalid obligation boundary")
    exact = Fraction(int(row["amount_minor"]), int(row["interval_ticks"])) * (tick-row["last_tick"]) + Fraction(row["remainder"])
    charge = exact.numerator // exact.denominator
    prior = int(row["arrears"])
    paid = min(prior + charge, balance)
    return dict(obligation_id=row["id"], start_tick=row["last_tick"], end_tick=tick,
        charge_minor=str(charge), paid_minor=str(paid), arrears_before_minor=str(prior),
        arrears_after_minor=str(prior+charge-paid), remainder=str(exact-charge))


def serialized(close):
    return {k: (str(v) if k.endswith("_minor") else v) for k,v in close.items()}


def insert_close(conn, close, request_id, final=False):
    conn.execute("""INSERT INTO tycoon.obligation_close
        (obligation_id,start_tick,end_tick,request_id,charge_minor,paid_minor,
         arrears_before_minor,arrears_after_minor,remainder,final)
        VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)""",
        (close["obligation_id"], close["start_tick"], close["end_tick"], request_id,
         int(close["charge_minor"]), int(close["paid_minor"]),
         int(close["arrears_before_minor"]), int(close["arrears_after_minor"]),
         close["remainder"], final))


def update_cursor(conn, close, *, ended_request=None):
    if ended_request is None:
        conn.execute("""UPDATE tycoon.obligation SET last_tick=%s,remainder=%s,arrears=%s
            WHERE id=%s""", (close["end_tick"],close["remainder"],
                            int(close["arrears_after_minor"]),close["obligation_id"]))
    else:
        conn.execute("""UPDATE tycoon.obligation SET last_tick=%s,remainder=%s,arrears=%s,
            active=false,ended_request=%s WHERE id=%s""",
            (close["end_tick"],close["remainder"],int(close["arrears_after_minor"]),
             ended_request,close["obligation_id"]))


def plan_register(conn, binding, request, package):
    package.require("time")
    if request.currency not in currencies(package):
        raise StateError("unknown obligation currency")
    accounts(conn,request.payer,request.recipient,request.currency)
    tick=binding["tick"]
    if tick+request.interval_ticks > 2**63-1 or conn.execute(
        "SELECT 1 FROM tycoon.obligation WHERE id=%s",(request.obligation_id,)).fetchone():
        raise StateError("obligation identity already used or invalid cadence")
    terms=dict(id=request.obligation_id,payer=request.payer,recipient=request.recipient,
        currency=request.currency,amount_minor=str(request.amount_minor),
        interval_ticks=request.interval_ticks,terms=request.terms,created_tick=tick,
        next_due=tick+request.interval_ticks,arrears_minor="0")
    def apply():
        conn.execute("""INSERT INTO tycoon.obligation
            (id,payer,recipient,currency,amount_minor,interval_ticks,terms,
             created_tick,last_tick,created_request)
             VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)""",
            (request.obligation_id,request.payer,request.recipient,request.currency,
             request.amount_minor,request.interval_ticks,request.terms,tick,tick,
             request.context.request_id))
        conn.execute("INSERT INTO tycoon.period VALUES (%s,%s,'fixed',%s)",
                     (PREFIX+request.obligation_id,tick+request.interval_ticks,request.interval_ticks))
    return tick,True,{"kind":"register_obligation","obligation":terms},apply


def verify_register(conn,binding,op,data,package):
    r=conn.execute("SELECT * FROM tycoon.obligation WHERE id=%s",(data["obligation_id"],)).fetchone()
    p=conn.execute("SELECT * FROM tycoon.period WHERE id=%s",(PREFIX+data["obligation_id"],)).fetchone()
    if (not r or not p or r["created_request"]!=op["request_id"]
        or r["created_tick"]!=binding["tick"] or r["last_tick"]!=binding["tick"]
        or not r["active"] or r["remainder"]!="0" or int(r["arrears"])!=0
        or r["ended_request"] is not None
        or any(r[k]!=data[k] for k in ("payer","recipient","currency","terms"))
        or int(r["amount_minor"])!=int(data["amount_minor"])
        or r["interval_ticks"]!=data["interval_ticks"]
        or p["cadence"]!="fixed" or p["interval_ticks"]!=r["interval_ticks"]
        or p["next_tick"]!=binding["tick"]+r["interval_ticks"]
        or op["receipt"].get("obligation")!={"id":r["id"],"payer":r["payer"],"recipient":r["recipient"],
             "currency":r["currency"],"amount_minor":str(r["amount_minor"]),
             "interval_ticks":r["interval_ticks"],"terms":r["terms"],
             "created_tick":r["created_tick"],"next_due":p["next_tick"],"arrears_minor":"0"}):
        raise StateError("obligation registration verification failed")


def plan_end(conn,binding,request,package):
    package.require("time")
    r=conn.execute("SELECT * FROM tycoon.obligation WHERE id=%s",(request.obligation_id,)).fetchone()
    if not r or not r["active"]:
        raise StateError("obligation not active")
    acc=accounts(conn,r["payer"],r["recipient"],r["currency"])
    balances={k:int(v["balance"]) for k,v in acc.items()}
    close=close_terms(r,binding["tick"],balances[r["payer"]])
    # A due close already settled at this exact tick. Closing the agreement
    # must not create a second occurrence or silently pay its existing arrears.
    if binding["tick"]==r["last_tick"]:
        close={**close,"paid_minor":"0",
               "arrears_after_minor":close["arrears_before_minor"]}
    amount=int(close["paid_minor"])
    settlement=None
    if amount:
        settlement=dict(id=uuid5(binding["campaign_id"],canonical(["obligation",r["id"],binding["tick"],"final"])),
            request_id=request.context.request_id,kind="transfer",currency=r["currency"],
            payer=r["payer"],recipient=r["recipient"],amount=amount,
            purpose=PREFIX+r["id"],tick=binding["tick"],asset_id=None,original_id=None,
            external=acc[r["payer"]]["control_id"]!=acc[r["recipient"]]["control_id"])
        balances[r["payer"]]-=amount
        balances[r["recipient"]]+=amount
    def apply():
        if settlement:
            _settle(conn,settlement,balances)
        if close["start_tick"]<close["end_tick"]:
            insert_close(conn,close,request.context.request_id,final=True)
        update_cursor(conn,close,ended_request=request.context.request_id)
        conn.execute("DELETE FROM tycoon.period WHERE id=%s",(PREFIX+r["id"],))
    return binding["tick"],True,dict(kind="end_obligation",obligation_id=r["id"],
        reason=request.reason,obligation_close=close,
        settlement=_serial(settlement) if settlement else None),apply


def verify_payment(conn,binding,r,close,request_id,leg,receipt=None):
    amount=int(close["paid_minor"])
    rows=conn.execute("""SELECT * FROM tycoon.settlement WHERE request_id=%s
        AND purpose=%s AND kind='transfer'""",(request_id,PREFIX+r["id"])).fetchall()
    if not amount:
        if rows or receipt is not None:
            raise StateError("unexpected obligation payment")
        return
    sid=uuid5(binding["campaign_id"],canonical(["obligation",r["id"],close["end_tick"],leg]))
    if (len(rows)!=1 or rows[0]["id"]!=sid or int(rows[0]["amount"])!=amount
        or (rows[0]["payer"],rows[0]["recipient"],rows[0]["currency"])!=
          (r["payer"],r["recipient"],r["currency"]) or rows[0]["tick"]!=close["end_tick"]
        or (receipt is not None and receipt!=_serial(rows[0]))):
        raise StateError("obligation payment verification failed")
    postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",(sid,)).fetchall()
    if {p["account_id"]:int(p["delta"]) for p in postings}!={r["payer"]:-amount,r["recipient"]:amount}:
        raise StateError("obligation posting verification failed")


def verify_end(conn,binding,op,data,package):
    r=conn.execute("SELECT * FROM tycoon.obligation WHERE id=%s",(data["obligation_id"],)).fetchone()
    rows=conn.execute("SELECT * FROM tycoon.obligation_close WHERE request_id=%s",(op["request_id"],)).fetchall()
    if (not r or r["active"] or r["ended_request"]!=op["request_id"] or r["last_tick"]!=binding["tick"]
        or conn.execute("SELECT 1 FROM tycoon.period WHERE id=%s",(PREFIX+r["id"],)).fetchone()
        or op["receipt"]["kind"]!="end_obligation" or op["receipt"]["reason"]!=data["reason"]
        or op["receipt"]["obligation_id"]!=r["id"]):
        raise StateError("obligation termination verification failed")
    if not rows:
        summary=op["receipt"]["obligation_close"]
        if (summary!={"obligation_id":r["id"],"start_tick":binding["tick"],
            "end_tick":binding["tick"],"charge_minor":"0","paid_minor":"0",
            "arrears_before_minor":str(int(r["arrears"])),
            "arrears_after_minor":str(int(r["arrears"])),"remainder":r["remainder"]}
            or op["receipt"]["settlement"] is not None
            or conn.execute("SELECT 1 FROM tycoon.settlement WHERE request_id=%s",
                            (op["request_id"],)).fetchone()):
            raise StateError("same-tick obligation termination mismatch")
        return
    if len(rows)!=1 or not rows[0]["final"] or rows[0]["obligation_id"]!=r["id"]:
        raise StateError("obligation final occurrence missing")
    close=rows[0]
    summary={k:(str(close[k]) if k.endswith("_minor") else close[k]) for k in
             ("obligation_id","start_tick","end_tick","charge_minor","paid_minor",
              "arrears_before_minor","arrears_after_minor","remainder")}
    if (summary!=op["receipt"]["obligation_close"] or r["remainder"]!=close["remainder"]
        or int(r["arrears"])!=int(close["arrears_after_minor"])):
        raise StateError("obligation final accrual verification failed")
    verify_payment(conn,binding,r,close,op["request_id"],"final",op["receipt"]["settlement"])


def verify_due(conn,binding,op,due_events):
    closes=conn.execute("""SELECT * FROM tycoon.obligation_close
        WHERE request_id=%s AND NOT final ORDER BY end_tick,obligation_id""",
        (op["request_id"],)).fetchall()
    expected=sorted((tick,key.removeprefix(PREFIX)) for tick,key in due_events)
    if [(r["end_tick"],r["obligation_id"]) for r in closes]!=expected:
        raise StateError("obligation time occurrences mismatch")
    for close in closes:
        r=conn.execute("SELECT * FROM tycoon.obligation WHERE id=%s",(close["obligation_id"],)).fetchone()
        prior=conn.execute("""SELECT * FROM tycoon.obligation_close WHERE obligation_id=%s
            AND end_tick<%s ORDER BY end_tick DESC LIMIT 1""",
            (r["id"],close["end_tick"])).fetchone() if r else None
        if not r:
            raise StateError("obligation missing")
        start=r["created_tick"] if prior is None else prior["end_tick"]
        arrears=0 if prior is None else int(prior["arrears_after_minor"])
        rem="0" if prior is None else prior["remainder"]
        exact=Fraction(int(r["amount_minor"]),int(r["interval_ticks"]))*(close["end_tick"]-start)+Fraction(rem)
        charge=exact.numerator//exact.denominator
        paid=int(close["paid_minor"])
        if (close["start_tick"]!=start or int(close["charge_minor"])!=charge
            or close["remainder"]!=str(exact-charge)
            or int(close["arrears_before_minor"])!=arrears
            or not 0<=paid<=charge+arrears
            or int(close["arrears_after_minor"])!=arrears+charge-paid):
            raise StateError("obligation accrual verification failed")
        if r["last_tick"]==close["end_tick"] and (
            r["remainder"]!=close["remainder"] or int(r["arrears"])!=int(close["arrears_after_minor"])):
            raise StateError("obligation cursor verification failed")
        verify_payment(conn,binding,r,close,op["request_id"],"due")

def view(conn,subject,limit=10,offset=0):
    """GM-only targeted view of actual outstanding contractual commitments."""
    if not isinstance(subject,str) or not subject.strip():
        raise StateError("obligation inspection subject required")
    rows=conn.execute("""SELECT o.*,p.next_tick,ap.owner_id AS payer_owner,
        ar.owner_id AS recipient_owner FROM tycoon.obligation o
        JOIN tycoon.account ap ON ap.id=o.payer
        JOIN tycoon.account ar ON ar.id=o.recipient
        LEFT JOIN tycoon.period p ON p.id=('obligation:' || o.id)
        WHERE o.id=%s OR ap.owner_id=%s OR ar.owner_id=%s
        ORDER BY o.active DESC,o.id LIMIT %s OFFSET %s""",
        (subject,subject,subject,limit+1,offset)).fetchall()
    result=[dict(id=r["id"],payer=r["payer"],recipient=r["recipient"],
        currency=r["currency"],amount_minor=str(int(r["amount_minor"])),
        interval_ticks=r["interval_ticks"],terms=r["terms"],active=r["active"],
        arrears_minor=str(int(r["arrears"])),last_tick=r["last_tick"],
        next_due_tick=r["next_tick"]) for r in rows[:limit]]
    return {"obligations":result,"truncated":len(rows)>limit}


@dataclass(frozen=True)
class SettleObligation:
    context: object
    obligation_id: str
    authority_ref: str

    def payload(self):
        return _payload(self,"settle_obligation",obligation_id=_text(self.obligation_id))


def plan_settle(conn,binding,request,package):
    package.require("time")
    r=conn.execute("SELECT * FROM tycoon.obligation WHERE id=%s",(request.obligation_id,)).fetchone()
    if not r or int(r["arrears"])<=0:
        raise StateError("no unpaid contractual arrears")
    acc=accounts(conn,r["payer"],r["recipient"],r["currency"])
    old={k:int(v["balance"]) for k,v in acc.items()}
    paid=min(old[r["payer"]],int(r["arrears"]))
    if paid<=0:
        raise StateError("no available funds for contractual arrears")
    balances={**old,r["payer"]:old[r["payer"]]-paid,
                   r["recipient"]:old[r["recipient"]]+paid}
    settlement=dict(id=request.context.request_id,request_id=request.context.request_id,
        kind="transfer",currency=r["currency"],payer=r["payer"],recipient=r["recipient"],
        amount=paid,purpose=PREFIX+r["id"],tick=binding["tick"],asset_id=None,
        original_id=None,external=acc[r["payer"]]["control_id"]!=acc[r["recipient"]]["control_id"])
    before=int(r["arrears"])
    def apply():
        _settle(conn,settlement,balances)
        conn.execute("UPDATE tycoon.obligation SET arrears=%s WHERE id=%s",
                     (before-paid,r["id"]))
    return binding["tick"],True,dict(kind="settle_obligation",obligation_id=r["id"],
        arrears_before_minor=str(before),paid_minor=str(paid),
        arrears_after_minor=str(before-paid),settlement=_serial(settlement),
        balances={k:str(v) for k,v in balances.items()}),apply


def verify_settle(conn,binding,op,data,package):
    r=conn.execute("SELECT * FROM tycoon.obligation WHERE id=%s",(data["obligation_id"],)).fetchone()
    receipt=op["receipt"]
    source=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(op["request_id"],)).fetchone()
    if not r or not source or source["request_id"]!=op["request_id"]:
        raise StateError("missing contractual arrears settlement")
    before=int(receipt["arrears_before_minor"])
    paid=int(receipt["paid_minor"])
    after=int(receipt["arrears_after_minor"])
    if (receipt["kind"]!="settle_obligation" or receipt["obligation_id"]!=r["id"]
        or not 0<paid<=before or after!=before-paid or int(r["arrears"])!=after
        or (source["payer"],source["recipient"],source["currency"],source["kind"],
            source["purpose"],source["tick"],int(source["amount"]))!=
           (r["payer"],r["recipient"],r["currency"],"transfer",PREFIX+r["id"],
            binding["tick"],paid)
        or receipt["settlement"]!=_serial(source)):
        raise StateError("contractual arrears resolution verification failed")
    postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",
                          (source["id"],)).fetchall()
    if {p["account_id"]:int(p["delta"]) for p in postings}!={r["payer"]:-paid,r["recipient"]:paid}:
        raise StateError("contractual arrears posting mismatch")
    acc=accounts(conn,r["payer"],r["recipient"],r["currency"])
    if (receipt["balances"]!={k:str(int(v["balance"])) for k,v in acc.items()}
        or int(acc[r["payer"]]["balance"])<0):
        raise StateError("contractual arrears balance mismatch")
