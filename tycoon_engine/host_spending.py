"""Frozen spending eligibility, direct settlement and evidence-backed correction.

The original purchase receipt and rate never change. Pending classification can
be resolved with a separate verified GM operation and a source-linked adjustment.
"""
from fractions import Fraction
from dataclasses import dataclass
from uuid import UUID
from psycopg.types.json import Jsonb
from .persistence import StateError, _payload
from .host import config as host_config,read as host_read,host_accounts
from .host_progress import state,advance
from . import host_cash as cash



@dataclass(frozen=True)
class ResolvePendingSpending:
    context: object
    purchase_id: UUID
    classification: str
    evidence_ref: str
    authority_ref: str

    def payload(self):
        if not isinstance(self.purchase_id,UUID) or self.classification not in ("eligible","excluded"):
            raise StateError("invalid spending resolution")
        if not isinstance(self.evidence_ref,str) or not self.evidence_ref.strip():
            raise StateError("spending resolution requires evidence")
        return _payload(self,"resolve_spending",purchase_id=str(self.purchase_id),
                        classification=self.classification,evidence_ref=self.evidence_ref)


def resolution(conn,purchase_id,*,prior_to=None):
    """Return the committed later decision, optionally as of a historical revision."""
    row=conn.execute("""SELECT receipt,result_revision FROM tycoon.operation
        WHERE verified AND receipt->>'kind'='resolve_spending'
        AND receipt->>'purchase_id'=%s ORDER BY result_revision DESC LIMIT 1""",
        (str(purchase_id),)).fetchone()
    if row and (prior_to is None or row["result_revision"]<prior_to):
        return row["receipt"]
    return None


def effective(conn,rule,purchase_id,*,prior_to=None):
    result=dict(rule)
    settled=resolution(conn,purchase_id,prior_to=prior_to)
    if settled:
        result["classification"]=settled["classification"]
        result["evidence"]=settled["evidence_ref"]
    return result


def remaining(conn,purchase_id,*,prior_to=None):
    source=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(purchase_id,)).fetchone()
    if not source or source["kind"]!="purchase":
        raise StateError("unknown original spending purchase")
    if prior_to is None:
        paid=conn.execute("""SELECT COALESCE(sum(amount),0) AS n FROM tycoon.settlement
            WHERE original_id=%s AND kind='refund'""",(purchase_id,)).fetchone()["n"]
    else:
        paid=conn.execute("""SELECT COALESCE(sum(s.amount),0) AS n FROM tycoon.settlement s
            JOIN tycoon.operation o ON o.request_id=s.request_id
            WHERE s.original_id=%s AND s.kind='refund' AND o.result_revision<%s""",
            (purchase_id,prior_to)).fetchone()["n"]
    net=int(source["amount"])-int(paid)
    if net<0:
        raise StateError("invalid remaining spending")
    return source,net

def own_interest(conn,actor,owner):
    # Conservative graph: any attributable equity in the recipient makes the
    # consideration ambiguous until its genuine independent share is evidenced.
    rows=conn.execute("""SELECT a.owner_id AS company,h.owner_id AS holder FROM tycoon.enterprise e
        JOIN tycoon.account a ON a.id=e.cash_account JOIN tycoon.equity q ON q.enterprise_id=e.id
        JOIN tycoon.account h ON h.id=q.holder_account""").fetchall()
    seen={actor}
    while True:
        new=seen|{r["company"] for r in rows if r["holder"] in seen}
        if new==seen:
            return owner in seen
        seen=new


def freeze(conn,c,package,source,evidence,before):
    accounts={r["id"]:r for r in conn.execute("SELECT * FROM tycoon.account WHERE id=ANY(%s)",([source["payer"],source["recipient"]],)).fetchall()}
    buyer,seller=accounts[source["payer"]],accounts[source["recipient"]]
    actor=c["actor_id"]
    if actor not in (buyer["owner_id"],buyer["control_id"]):
        return None
    if (not source["external"] or buyer["owner_id"]==seller["owner_id"]
        or actor in (seller["owner_id"],seller["control_id"])):
        classification="excluded"
    elif not evidence or source["currency"]!=c["currency"] or own_interest(conn,actor,seller["owner_id"]):
        classification="pending"
    else:
        classification="eligible"
    rate=Fraction(2)+Fraction(int(before["level"])-1,4)+int(before["evolution"])
    return dict(purchase_id=source["id"],actor_id=actor,currency=source["currency"],
                classification=classification,evidence=evidence,rate=str(rate),
                reference_minor=package.configuration["system"]["daily"]["reference_minor"])


def freeze_plain(r):
    return {**r,"purchase_id":str(r["purchase_id"]),"reference_minor":str(int(r["reference_minor"]))}


def adjustment(conn,source,rule):
    original=source if source["kind"]=="purchase" else conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",(source["original_id"],)).fetchone()
    prior=0 if source["kind"]=="purchase" else int(conn.execute("""SELECT COALESCE(sum(amount),0) AS n FROM tycoon.settlement
        WHERE original_id=%s AND kind='refund' AND id<>%s""",(original["id"],source["id"])).fetchone()["n"])
    remaining=int(original["amount"])-prior
    rate=Fraction(rule["rate"])
    if source["kind"]=="purchase":
        gross=(remaining*rate)//1
        net=remaining
    else:
        net=-int(source["amount"])
        if remaining+net<0:
            raise StateError("invalid refund consideration")
        gross=((remaining+net)*rate)//1-(remaining*rate)//1
    xp=Fraction(net,1000*int(rule["reference_minor"]))
    return gross,xp


def plan(conn,binding,package,source,balances,evidence):
    c=host_config(package)
    if c is None or source["kind"] not in ("purchase","refund"):
        return None,balances,lambda:None
    h=host_read(conn,package,c["actor_id"])
    if h["status"]!="active":
        return None,balances,lambda:None
    before=state(h)
    rule=freeze(conn,c,package,source,evidence,before) if source["kind"]=="purchase" else conn.execute("SELECT * FROM tycoon.system_spend WHERE purchase_id=%s",(source["original_id"],)).fetchone()
    if source["kind"]=="refund" and rule:
        rule=effective(conn,rule,source["original_id"])
    if not rule:
        return None,balances,lambda:None
    new_rule=source["kind"]=="purchase"
    details={"classification":freeze_plain(rule)}
    if rule["classification"]!="eligible":
        def apply_rule():
            if new_rule:
                insert_rule(conn,rule)
        return details,balances,apply_rule
    from .host_choices import point_balance
    if int(h["sp"])!=point_balance(conn,package,c["actor_id"]):
        raise StateError("host points do not reconcile")
    gross,xp=adjustment(conn,source,rule)
    after,minted,unlocks=advance(before,xp)
    accounts=host_accounts(conn,c)
    start={k:balances.get(k,int(v["balance"])) for k,v in accounts.items()}
    prior=cash.debt(conn,c["actor_id"],c["currency"])
    row,settlement=cash.event(binding,c,source["id"],source["request_id"],source["tick"],"spending",gross,prior,start[c["account"]])
    final={**balances,**start}
    if settlement:
        final[settlement["payer"]]-=settlement["amount"]
        final[settlement["recipient"]]+=settlement["amount"]
    details.update(cash=cash.plain(row),xp_delta=str(xp),before=before,after=after,
                   points_minted=str(minted),unlocks=[str(n) for n in unlocks],
                   balances={k:str(final[k]) for k in start})
    def apply():
        if new_rule:
            insert_rule(conn,rule)
        cash.apply(conn,row,settlement,start.copy())
        conn.execute("""INSERT INTO tycoon.system_spend_adjustment
            (source_id,purchase_id,actor_id,xp_delta,points_minted,before_state,after_state)
            VALUES (%s,%s,%s,%s,%s,%s,%s)""",
            (source["id"],rule["purchase_id"],c["actor_id"],str(xp),minted,Jsonb(before),Jsonb(after)))
        q=Fraction(after["xp"])
        conn.execute("""UPDATE tycoon.system_host SET xp_n=%s,xp_d=%s,xp_highwater=%s,level=%s,evolution=%s,sp=%s WHERE actor_id=%s""",
            (q.numerator,q.denominator,int(after["highwater"]),int(after["level"]),int(after["evolution"]),int(after["sp"]),c["actor_id"]))
        for i,n in enumerate(unlocks,int(before["evolution"])+1):
            conn.execute("INSERT INTO tycoon.system_evolution_unlock VALUES (%s,%s,%s,%s,'pending_adapter')",
                         (c["actor_id"],i,n,source["request_id"]))
    return details,final,apply


def insert_rule(conn,rule):
    conn.execute("""INSERT INTO tycoon.system_spend
        (purchase_id,actor_id,currency,classification,evidence,rate,reference_minor)
        VALUES (%(purchase_id)s,%(actor_id)s,%(currency)s,%(classification)s,%(evidence)s,%(rate)s,%(reference_minor)s)""",rule)


def verify(conn,binding,op,data,package,source,later_deltas):
    c=host_config(package)
    if c is None:
        return
    h=host_read(conn,package,c["actor_id"])
    receipt=op["receipt"].get("host_spending")
    rid=source["id"] if source["kind"]=="purchase" else source["original_id"]
    rule=conn.execute("SELECT * FROM tycoon.system_spend WHERE purchase_id=%s",(rid,)).fetchone() if rid else None
    if source["kind"]=="refund" and rule:
        rule=effective(conn,rule,rid,prior_to=op["result_revision"])
    if source["kind"] not in ("purchase","refund") or h["status"]!="active":
        if receipt:
            raise StateError("unexpected host spending")
        return
    if not rule:
        if receipt or (source["kind"]=="purchase" and freeze(conn,c,package,source,data.get("eligibility_ref"),state(h)) is not None):
            raise StateError("missing host spending classification")
        return
    if not receipt or receipt["classification"]!=freeze_plain(rule):
        raise StateError("host spending classification verification failed")
    record=conn.execute("SELECT * FROM tycoon.system_spend_adjustment WHERE source_id=%s",(source["id"],)).fetchone()
    if rule["classification"]!="eligible":
        if "cash" in receipt or (record and not (source["kind"]=="purchase" and resolution(conn,rid))):
            raise StateError("unclassified consideration credited")
        earned=conn.execute("SELECT before_state FROM tycoon.system_earned_xp WHERE request_id=%s ORDER BY ordinal LIMIT 1",(op["request_id"],)).fetchone()
        opening=earned["before_state"] if earned else state(h)
        if source["kind"]=="purchase" and freeze_plain(freeze(conn,c,package,source,data.get("eligibility_ref"),opening))!=receipt["classification"]:
            raise StateError("host classification changed")
        return
    gross,xp=adjustment(conn,source,rule)
    before=receipt["before"]
    after,minted,unlocks=advance(before,xp)
    if (not record or record["purchase_id"]!=rule["purchase_id"] or record["actor_id"]!=c["actor_id"]
        or record["xp_delta"]!=str(xp) or int(record["points_minted"])!=minted
        or record["before_state"]!=before or record["after_state"]!=after
        or receipt["after"]!=after or receipt["xp_delta"]!=str(xp) or receipt["points_minted"]!=str(minted)
        or receipt["unlocks"]!=[str(n) for n in unlocks]):
        raise StateError("host XP adjustment verification failed")
    if source["kind"]=="purchase" and freeze(conn,c,package,source,data.get("eligibility_ref"),before)!=rule:
        raise StateError("frozen spending rate verification failed")
    # Reconstruct prior net XP from independent source-linked entries.
    prior_xp=sum((Fraction(r["xp_delta"]) for r in conn.execute(
        "SELECT xp_delta FROM tycoon.system_spend_adjustment WHERE actor_id=%s AND source_id<>%s",(c["actor_id"],source["id"])).fetchall()),Fraction())
    from .host_earned import recognized
    prior_xp+=recognized(conn,c["actor_id"],op["request_id"])[0]
    if prior_xp!=Fraction(before["xp"]):
        raise StateError("host XP source reconciliation failed")
    actual=state(h)
    daily=int(conn.execute("SELECT COALESCE(sum(points),0) AS n FROM tycoon.system_day WHERE request_id=%s",(op["request_id"],)).fetchone()["n"])
    earned=conn.execute("SELECT before_state FROM tycoon.system_earned_xp WHERE request_id=%s ORDER BY ordinal LIMIT 1",(op["request_id"],)).fetchone()
    if earned:
        actual=earned["before_state"]
    else:
        actual["sp"]=str(int(actual["sp"])-daily)
    if actual!=after:
        raise StateError("host progression state verification failed")
    from .host_choices import point_balance
    if int(h["sp"])!=point_balance(conn,package,c["actor_id"]):
        raise StateError("host point ledger verification failed")
    accounts=host_accounts(conn,c)
    final={k:int(v["balance"])-later_deltas.get(k,0) for k,v in accounts.items()}
    posted=int(receipt["cash"]["posted_minor"])
    prior=cash.debt(conn,c["actor_id"],c["currency"],exclude_request=op["request_id"])
    row,settlement=cash.event(binding,c,source["id"],op["request_id"],source["tick"],"spending",gross,prior,final[c["account"]]-posted)
    if receipt["cash"]!=cash.plain(row) or receipt["balances"]!={k:str(v) for k,v in final.items()}:
        raise StateError("host spending balance verification failed")
    cash.verify(conn,row,settlement)
    actual_unlocks=conn.execute("SELECT stage,threshold_level,status FROM tycoon.system_evolution_unlock WHERE request_id=%s AND stage<=%s ORDER BY stage",(op["request_id"],int(after["evolution"]))).fetchall()
    if actual_unlocks!=[dict(stage=i,threshold_level=n,status="pending_adapter") for i,n in enumerate(unlocks,int(before["evolution"])+1)]:
        raise StateError("host evolution entitlement verification failed")


def plan_resolution(conn,binding,request,package):
    c=host_config(package)
    if c is None or host_read(conn,package,c["actor_id"])["status"]!="active":
        raise StateError("spending resolution requires active host")
    if resolution(conn,request.purchase_id):
        raise StateError("spending purchase already resolved")
    frozen=conn.execute("SELECT * FROM tycoon.system_spend WHERE purchase_id=%s",
                        (request.purchase_id,)).fetchone()
    if not frozen or frozen["classification"]!="pending" or frozen["actor_id"]!=c["actor_id"]:
        raise StateError("spending purchase is not pending")
    original,net=remaining(conn,request.purchase_id)
    details=dict(kind="resolve_spending",purchase_id=str(request.purchase_id),
                 classification=request.classification,evidence_ref=request.evidence_ref,
                 net_consideration_minor=str(net),original_rate=frozen["rate"])
    if request.classification=="excluded":
        return binding["tick"],True,details,lambda:None
    accounts={r["id"]:r for r in conn.execute(
        "SELECT * FROM tycoon.account WHERE id=ANY(%s)",
        ([original["payer"],original["recipient"]],)).fetchall()}
    buyer,seller=accounts[original["payer"]],accounts[original["recipient"]]
    if (not original["external"] or original["currency"]!=c["currency"]
        or c["actor_id"] not in (buyer["owner_id"],buyer["control_id"])
        or buyer["owner_id"]==seller["owner_id"]
        or c["actor_id"] in (seller["owner_id"],seller["control_id"])
        or own_interest(conn,c["actor_id"],seller["owner_id"])):
        raise StateError("independent consideration not established")
    from .host_choices import point_balance
    h=host_read(conn,package,c["actor_id"])
    if int(h["sp"])!=point_balance(conn,package,c["actor_id"]):
        raise StateError("host points do not reconcile")
    before=state(h)
    rate=Fraction(frozen["rate"])
    gross=(net*rate)//1
    xp=Fraction(net,1000*int(frozen["reference_minor"]))
    after,minted,unlocks=advance(before,xp)
    owned=host_accounts(conn,c)
    start={k:int(v["balance"]) for k,v in owned.items()}
    prior=cash.debt(conn,c["actor_id"],c["currency"])
    row,settlement=cash.event(binding,c,request.purchase_id,request.context.request_id,
                               binding["tick"],"spending",gross,prior,start[c["account"]])
    final=start.copy()
    if settlement:
        final[settlement["payer"]]-=settlement["amount"]
        final[settlement["recipient"]]+=settlement["amount"]
    details["host_spending"]=dict(cash=cash.plain(row),xp_delta=str(xp),
        before=before,after=after,points_minted=str(minted),
        unlocks=[str(n) for n in unlocks],balances={k:str(v) for k,v in final.items()})
    def apply():
        cash.apply(conn,row,settlement,start.copy())
        conn.execute("""INSERT INTO tycoon.system_spend_adjustment
            (source_id,purchase_id,actor_id,xp_delta,points_minted,before_state,after_state)
            VALUES (%s,%s,%s,%s,%s,%s,%s)""",
            (request.purchase_id,request.purchase_id,c["actor_id"],str(xp),
             minted,Jsonb(before),Jsonb(after)))
        q=Fraction(after["xp"])
        conn.execute("""UPDATE tycoon.system_host SET xp_n=%s,xp_d=%s,
            xp_highwater=%s,level=%s,evolution=%s,sp=%s WHERE actor_id=%s""",
            (q.numerator,q.denominator,int(after["highwater"]),int(after["level"]),
             int(after["evolution"]),int(after["sp"]),c["actor_id"]))
        for i,n in enumerate(unlocks,int(before["evolution"])+1):
            conn.execute("INSERT INTO tycoon.system_evolution_unlock VALUES (%s,%s,%s,%s,'pending_adapter')",
                         (c["actor_id"],i,n,request.context.request_id))
    return binding["tick"],True,details,apply


def verify_resolution(conn,binding,op,data,package):
    c=host_config(package)
    if c is None:
        raise StateError("spending resolution missing host")
    frozen=conn.execute("SELECT * FROM tycoon.system_spend WHERE purchase_id=%s",
                        (UUID(data["purchase_id"]),)).fetchone()
    if not frozen or frozen["classification"]!="pending" or frozen["actor_id"]!=c["actor_id"]:
        raise StateError("invalid original spending classification")
    source,net=remaining(conn,UUID(data["purchase_id"]),prior_to=op["result_revision"])
    receipt=op["receipt"]
    if any(receipt.get(k)!=v for k,v in dict(
        kind="resolve_spending",purchase_id=data["purchase_id"],
        classification=data["classification"],evidence_ref=data["evidence_ref"],
        original_rate=frozen["rate"],net_consideration_minor=str(net)).items()):
        raise StateError("spending resolution receipt mismatch")
    linked=conn.execute("""SELECT * FROM tycoon.system_spend_adjustment
        WHERE source_id=%s""",(source["id"],)).fetchone()
    cash_row=conn.execute("SELECT * FROM tycoon.system_cash_event WHERE source_id=%s",
                          (source["id"],)).fetchone()
    if data["classification"]=="excluded":
        if linked or cash_row or "host_spending" in receipt:
            raise StateError("excluded spending produced entitlement")
        return
    accounts={r["id"]:r for r in conn.execute(
        "SELECT * FROM tycoon.account WHERE id=ANY(%s)",
        ([source["payer"],source["recipient"]],)).fetchall()}
    buyer,seller=accounts[source["payer"]],accounts[source["recipient"]]
    if (not source["external"] or source["currency"]!=c["currency"]
        or c["actor_id"] not in (buyer["owner_id"],buyer["control_id"])
        or buyer["owner_id"]==seller["owner_id"]
        or c["actor_id"] in (seller["owner_id"],seller["control_id"])
        or own_interest(conn,c["actor_id"],seller["owner_id"])):
        raise StateError("resolved consideration invalid")
    result=receipt.get("host_spending")
    if not result or not linked or not cash_row:
        raise StateError("spending correction settlement missing")
    before=result["before"]
    gross=(net*Fraction(frozen["rate"]))//1
    xp=Fraction(net,1000*int(frozen["reference_minor"]))
    after,minted,unlocks=advance(before,xp)
    if (linked["purchase_id"]!=source["id"] or linked["actor_id"]!=c["actor_id"]
        or linked["xp_delta"]!=str(xp) or int(linked["points_minted"])!=minted
        or linked["before_state"]!=before or linked["after_state"]!=after
        or result["after"]!=after or result["xp_delta"]!=str(xp)
        or result["points_minted"]!=str(minted)
        or result["unlocks"]!=[str(n) for n in unlocks]):
        raise StateError("spending correction XP mismatch")
    from .host_choices import point_balance
    h=host_read(conn,package,c["actor_id"])
    if state(h)!=after or int(h["sp"])!=point_balance(conn,package,c["actor_id"]):
        raise StateError("spending correction host state mismatch")
    owned=host_accounts(conn,c)
    posted=int(result["cash"]["posted_minor"])
    before_cash={k:int(v["balance"]) for k,v in owned.items()}
    before_cash[c["account"]]-=posted
    before_cash[c["issuer"]]+=posted
    prior=cash.debt(conn,c["actor_id"],c["currency"],exclude_request=op["request_id"])
    expected,settlement=cash.event(binding,c,source["id"],op["request_id"],
        binding["tick"],"spending",gross,prior,before_cash[c["account"]])
    if result["cash"]!=cash.plain(expected) or result["balances"]!={k:str(v["balance"]) for k,v in owned.items()}:
        raise StateError("spending correction cash mismatch")
    cash.verify(conn,expected,settlement)
    actual=conn.execute("""SELECT stage,threshold_level,status FROM tycoon.system_evolution_unlock
        WHERE request_id=%s ORDER BY stage""",(op["request_id"],)).fetchall()
    if actual!=[dict(stage=i,threshold_level=n,status="pending_adapter") for i,n in enumerate(
        unlocks,int(before["evolution"])+1)]:
        raise StateError("spending correction evolution mismatch")
