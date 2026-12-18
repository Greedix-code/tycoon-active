"""Direct settled purchase/refund adapter. Actual independence evidence is required.

Ambiguous or unsupported consideration is durably recorded as pending; this
slice does not guess beneficial interest or automatically settle pending cases.
"""
from fractions import Fraction
from psycopg.types.json import Jsonb
from .persistence import StateError
from .host import config as host_config,read as host_read,host_accounts
from .host_progress import state,advance
from . import host_cash as cash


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
        if record or "cash" in receipt:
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
