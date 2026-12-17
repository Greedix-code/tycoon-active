"""Configured fictional spending benefits, settled with the original payment.

The original eligibility and rate are frozen. Refunds reverse the difference
between cumulative rounded entitlements, never a newly configured rate.
No predicted benefit can fund its triggering purchase.
"""
from fractions import Fraction
from uuid import uuid5

from .persistence import StateError, canonical
from .economy import _accounts, _settle, _serial, _text, currencies


def rate_of(value):
    if type(value) is not int and not isinstance(value,str):
        raise StateError("exact benefit rate required")
    try:
        rate=Fraction(value)
    except (ValueError,ZeroDivisionError) as exc:
        raise StateError("invalid benefit rate") from exc
    if rate<0:
        raise StateError("negative benefit rate")
    return rate


def rounded(amount,rate):
    exact=amount*rate
    return exact.numerator//exact.denominator


def match(package,purchase,owner):
    if "system" not in package.capabilities:
        return None
    rules=package.configuration["system"].get("spending_benefits",{})
    found=[]
    for key,rule in sorted(rules.items()):
        _text(key)
        rate=rate_of(rule["rate"])
        _text(rule["issuer"])
        _text(rule["owner"])
        _text(rule["purpose"])
        if rule["currency"] not in currencies(package):
            raise StateError("invalid benefit currency")
        if (purchase["kind"]=="purchase" and purchase["external"]
            and (owner,purchase["currency"],purchase["purpose"])==
                (rule["owner"],rule["currency"],rule["purpose"])):
            found.append({"rule_id":key,"issuer":rule["issuer"],"rate":str(rate),
                          "initial_minor":str(rounded(int(purchase["amount"]),rate))})
    if len(found)>1:
        raise StateError("overlapping spending benefit rules")
    return found[0] if found else None


def frozen(conn,purchase_id):
    row=conn.execute("SELECT * FROM tycoon.spending_benefit WHERE purchase_id=%s",(purchase_id,)).fetchone()
    if not row:
        return None
    return {"rule_id":row["rule_id"],"issuer":row["issuer"],"rate":row["rate"],
            "initial_minor":str(int(row["initial_minor"]))}


def terms(conn,package,source,owner):
    if source["kind"]=="purchase":
        original=source
        entitlement=match(package,source,owner)
        delta=int(entitlement["initial_minor"]) if entitlement else 0
    elif source["kind"]=="refund":
        original=conn.execute("SELECT * FROM tycoon.settlement WHERE id=%s",
                              (source["original_id"],)).fetchone()
        entitlement=frozen(conn,source["original_id"])
        delta=0
        if entitlement:
            rate=rate_of(entitlement["rate"])
            previous=int(conn.execute("""SELECT COALESCE(sum(amount),0) AS n FROM tycoon.settlement
                WHERE original_id=%s AND kind='refund' AND id<>%s""",
                (original["id"],source["id"])).fetchone()["n"])
            gross=int(original["amount"])
            if (not 0<=previous+int(source["amount"])<=gross
                or int(entitlement["initial_minor"])!=rounded(gross,rate)):
                raise StateError("invalid frozen benefit basis")
            delta=rounded(gross-previous-int(source["amount"]),rate)-rounded(gross-previous,rate)
            prior=conn.execute("""SELECT COALESCE(sum(amount_minor),0) AS n
                FROM tycoon.benefit_adjustment WHERE purchase_id=%s AND source_id<>%s""",
                (original["id"],source["id"])).fetchone()["n"]
            if int(prior)!=rounded(gross-previous,rate):
                raise StateError("benefit ledger does not reconcile")
            historic=conn.execute("SELECT receipt,verified FROM tycoon.operation WHERE request_id=%s",
                                  (original["request_id"],)).fetchone()
            if (not historic or not historic["verified"] or
                historic["receipt"].get("benefit",{}).get("entitlement")!=entitlement):
                raise StateError("original benefit evidence mismatch")
    else:
        return None,None,0
    return original,entitlement,delta


def movement(binding,source,original,entitlement,delta):
    if not delta:
        return None
    issuer,beneficiary=entitlement["issuer"],original["payer"]
    payer,recipient=(issuer,beneficiary) if delta>0 else (beneficiary,issuer)
    return dict(id=uuid5(binding["campaign_id"],canonical(["spending_benefit",str(source["id"])])),
        request_id=source["request_id"],kind="system_credit" if delta>0 else "system_debit",
        currency=source["currency"],payer=payer,recipient=recipient,amount=abs(delta),
        purpose="spending_benefit",tick=source["tick"],asset_id=None,original_id=None,external=False)


def plan(conn,binding,package,source,owner,balances):
    original,entitlement,delta=terms(conn,package,source,owner)
    if entitlement is None:
        return None,balances,lambda:None
    issuer,beneficiary=entitlement["issuer"],original["payer"]
    accounts=_accounts(conn,issuer,beneficiary,source["currency"],opening=True)
    final=balances.copy()
    child=movement(binding,source,original,entitlement,delta)
    final[beneficiary]=final.get(beneficiary,int(accounts[beneficiary]["balance"]))+delta
    final[issuer]=int(accounts[issuer]["balance"])-delta
    if final[beneficiary]<0:
        raise StateError("insufficient funds for benefit reversal")
    result={"purchase_id":str(original["id"]),"entitlement":entitlement,
            "delta_minor":str(delta),"settlement":_serial(child) if child else None,
            "issuer_balance":str(final[issuer])}
    def apply():
        if source["kind"]=="purchase":
            conn.execute("INSERT INTO tycoon.spending_benefit VALUES (%s,%s,%s,%s,%s)",
                (original["id"],entitlement["rule_id"],issuer,entitlement["rate"],int(entitlement["initial_minor"])))
        if child:
            _settle(conn,child,{k:final[k] for k in (issuer,beneficiary)})
        conn.execute("INSERT INTO tycoon.benefit_adjustment VALUES (%s,%s,%s,%s)",
                     (source["id"],original["id"],delta,child["id"] if child else None))
    return result,final,apply


def verify(conn,binding,op,package,source,owner):
    receipt=op["receipt"]
    original,entitlement,delta=terms(conn,package,source,owner)
    adjustment=conn.execute("SELECT * FROM tycoon.benefit_adjustment WHERE source_id=%s",
                            (source["id"],)).fetchone()
    children=conn.execute("""SELECT * FROM tycoon.settlement WHERE request_id=%s
        AND kind IN ('system_credit','system_debit') AND purpose='spending_benefit'""",(op["request_id"],)).fetchall()
    if entitlement is None:
        if adjustment or children or "benefit" in receipt or (source["kind"]=="purchase" and frozen(conn,source["id"])):
            raise StateError("unexpected spending benefit")
        return
    if frozen(conn,original["id"])!=entitlement:
        raise StateError("frozen benefit verification failed")
    child=movement(binding,source,original,entitlement,delta)
    issuer,beneficiary=entitlement["issuer"],original["payer"]
    accounts=_accounts(conn,issuer,beneficiary,source["currency"],opening=True)
    expected={"purchase_id":str(original["id"]),"entitlement":entitlement,
              "delta_minor":str(delta),"settlement":_serial(child) if child else None,
              "issuer_balance":str(int(accounts[issuer]["balance"]))}
    if (receipt.get("benefit")!=expected or not adjustment
        or adjustment["purchase_id"]!=original["id"] or int(adjustment["amount_minor"])!=delta
        or adjustment["benefit_settlement"]!=(child["id"] if child else None)
        or [_serial(r) for r in children]!=([_serial(child)] if child else [])):
        raise StateError("spending benefit verification failed")
    if child:
        postings=conn.execute("SELECT account_id,delta FROM tycoon.posting WHERE settlement_id=%s",
                              (child["id"],)).fetchall()
        if {r["account_id"]:int(r["delta"]) for r in postings}!={issuer:-delta,beneficiary:delta}:
            raise StateError("benefit posting verification failed")
