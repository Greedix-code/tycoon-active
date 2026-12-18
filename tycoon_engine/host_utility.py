"""Read-only host status from one verified database snapshot.

Only host-owned current facts are projected. Unspecified awards, generator
weights, hidden world knowledge, and unimplemented capabilities are excluded.
"""
from .host import require_active,view as host_view,config as host_config
from .economy import holdings,currencies
from .progression import view as character_view,definitions,exact
from .host_cash import debt
from .host_daily import day_index
from .persistence import StateError


def status(conn,binding,package,actor,limit=10,offset=0):
    if host_config(package) is None:
        raise StateError("host status unavailable")
    require_active(conn,package,actor)
    h=host_view(conn,package,actor)
    current=character_view(conn,binding,package,actor)
    defs,_=definitions(package)
    groups={k:{} for k in ("attribute","skill","resource","condition")}
    for key,value in current["base"].items():
        kind=defs[key]["kind"]
        # Unacquired zero-valued placeholders are not owned skills.
        if kind=="skill" and exact(value)==0:
            continue
        entry={"base":value,"effective":current["effective"][key]}
        if key in current["ranks"]:
            entry["rank"]=current["ranks"][key]
        groups[kind][key]=entry
    skills=sorted(groups["skill"].items())
    groups["skill"]=dict(skills[offset:offset+limit])
    awards=conn.execute("""SELECT delivery_status,count(*) AS n
        FROM tycoon.system_award_specification WHERE actor_id=%s GROUP BY delivery_status""",(actor,)).fetchall()
    auto=conn.execute("""SELECT count(*) AS n FROM tycoon.system_award a
        JOIN tycoon.system_draw_credit c ON c.id=a.credit_id
        WHERE c.actor_id=%s AND a.status='delivered'""",(actor,)).fetchone()["n"]
    # A balance and a known asset value are not a complete net-worth estimate.
    obligations={k:str(n) for k in currencies(package) if (n:=debt(conn,actor,k))>0}
    day=day_index(h["awakening_tick"],binding["tick"])
    claimed=bool(conn.execute("SELECT 1 FROM tycoon.system_sign_in WHERE actor_id=%s AND day_index=%s",(actor,day)).fetchone())
    from .host_earned import achievements
    earned_achievements=achievements(conn,package,actor,limit,offset)
    from .host_sites import available as available_sites
    return {"revision":binding["revision"],"tick":binding["tick"],"host":h,
            "achievements":earned_achievements,"available_site_claims":available_sites(conn,actor,limit,offset),
            "holdings":holdings(conn,package,actor),"known_system_obligations_minor":obligations,
            "attributes":groups["attribute"],"skills":groups["skill"],
            "skills_truncated":len(skills)>offset+limit,"skill_count":len(skills),
            "resources":groups["resource"],"conditions":groups["condition"],
            "knowledge":current["knowledge"],"abilities":current["abilities"],
            "award_counts":{"delivered":int(auto)+sum(int(r["n"]) for r in awards if r["delivery_status"]=="delivered"),
                            "pending_delivery":sum(int(r["n"]) for r in awards if r["delivery_status"]=="pending_adapter")},
            "elapsed_day":day,"daily_sign_in_available":not claimed}


def owned_asset(conn,binding,package,actor,asset_id):
    if host_config(package) is None:
        raise StateError("host appraisal unavailable")
    require_active(conn,package,actor)
    row=conn.execute("""SELECT id,name,category,valuation_currency,valuation_minor,
        valuation_tick,valuation_source FROM tycoon.asset WHERE id=%s AND owner_id=%s
        AND NOT EXISTS (SELECT 1 FROM tycoon.system_physical_lot l WHERE l.asset_id=asset.id AND l.quantity=0)""",
        (asset_id,actor)).fetchone()
    if row is None:
        raise StateError("asset outside verified host ownership")
    value=row["valuation_minor"]
    valuation=None if value is None else dict(currency=row["valuation_currency"],
        amount_minor=str(int(value)),tick=row["valuation_tick"],basis=row["valuation_source"])
    return {"revision":binding["revision"],"tick":binding["tick"],"id":row["id"],
            "name":row["name"],"category":row["category"],"valuation":valuation,
            "valuation_known":valuation is not None,"scope":"owned_asset_record"}
