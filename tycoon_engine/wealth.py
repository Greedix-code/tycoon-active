"""Direct ownership wealth view, with an explicit equity-value basis.

An enterprise's quoted equity value includes its underlying net assets. We
never add its cash/assets again to the shareholder's attributable wealth.
Unknown values remain unknown; no implicit FX, appraisal or debt estimates.
"""
from collections import defaultdict
from fractions import Fraction

from .economy import currencies, holdings, _text
from .persistence import StateError


def wealth(conn,package,owner_id):
    _text(owner_id)
    allowed=currencies(package)
    direct=holdings(conn,package,owner_id)
    rows=conn.execute("""SELECT e.id,e.valuation_currency,e.valuation_minor,e.valuation_tick,
        e.valuation_source,a.owner_id AS enterprise_owner,a.control_id,
        h.owner_id AS holder_owner,q.share_n,q.share_d
        FROM tycoon.enterprise e JOIN tycoon.account a ON a.id=e.cash_account
        JOIN tycoon.equity q ON q.enterprise_id=e.id
        JOIN tycoon.account h ON h.id=q.holder_account ORDER BY e.id,h.id""").fetchall()
    groups=defaultdict(list)
    for r in rows:
        groups[r["id"]].append(r)
    count=conn.execute("SELECT count(*) AS n FROM tycoon.enterprise").fetchone()["n"]
    if len(groups)!=count:
        raise StateError("enterprise equity incomplete")
    equity=defaultdict(Fraction)
    controlled=defaultdict(Fraction)
    unknown=0
    controlled_unknown=0
    enterprise_owners={rs[0]["enterprise_owner"] for rs in groups.values()}
    for rs in groups.values():
        row=rs[0]
        # This initial basis is for direct holdings only, not corporate cross-holdings.
        if any(r["holder_owner"] in enterprise_owners for r in rs):
            raise StateError("nested equity valuation not supported")
        shares=[Fraction(int(r["share_n"]),int(r["share_d"])) for r in rs]
        if sum(shares,Fraction())!=1:
            raise StateError("enterprise equity does not reconcile")
        share=sum((s for r,s in zip(rs,shares) if r["holder_owner"]==owner_id),Fraction())
        controls=row["control_id"]==owner_id
        if row["enterprise_owner"]==owner_id and (share or controls):
            raise StateError("enterprise and personal ownership basis overlap")
        if not share and not controls:
            continue
        currency=row["valuation_currency"]
        if currency is None:
            unknown+=int(bool(share))
            controlled_unknown+=int(controls)
            continue
        if currency not in allowed:
            raise StateError("unknown equity valuation currency")
        value=int(row["valuation_minor"])
        if share:
            equity[currency]+=value*share
        if controls:
            controlled[currency]+=value
    totals=defaultdict(Fraction)
    for source in (direct["cash_minor"],direct["known_asset_value_minor"],equity):
        for currency,value in source.items():
            totals[currency]+=Fraction(value)
    # Report exact fractional minor units as strings; no rounding or conversion.
    # Full controlled enterprise values are a separate reference, not additive.
    return {"basis":"direct_attributable_equity","owner_id":owner_id,
            "cash_minor":direct["cash_minor"],
            "known_direct_asset_value_minor":direct["known_asset_value_minor"],
            "known_attributable_equity_minor":{k:str(v) for k,v in sorted(equity.items())},
            "known_attributable_wealth_minor":{k:str(v) for k,v in sorted(totals.items())},
            "unknown_direct_asset_count":direct["unknown_valuation_count"],
            "unknown_equity_count":unknown,
            "valuation_complete":not (unknown or direct["unknown_valuation_count"]),
            "controlled_full_equity_value_reference_minor":{k:str(v) for k,v in sorted(controlled.items())},
            "controlled_unknown_equity_count":controlled_unknown}
