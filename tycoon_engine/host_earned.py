"""Chronological, source-linked independent mastery and objective recognition.

Native continuous training alone is supported here. Direct System awards
cannot enter this path. A future rank is recognized once, not once per
interval; accepted matching objectives complete automatically.
"""
from fractions import Fraction
from uuid import UUID,uuid5
from psycopg.types.json import Jsonb
from .persistence import StateError,canonical
from .host import config as host_config,read as host_read
from .host_progress import state,advance,level_for,thresholds
from .progression import exact,definitions,read,rank_at
from .host_offers import RANKS
from .host_choices import credit_for,insert_credit

RANK_XP=(2,5,15,40,100)


def crossing_ids(d,before,after):
    if d["kind"]!="skill" or exact(after)<=exact(before):
        return []
    return [r["id"] for r in d.get("ranks",()) if exact(before)<exact(r["at"])<=exact(after)]


def existing(conn,actor,exclude=None):
    return {(r["track"],r["event_key"]) for r in conn.execute(
        """SELECT track,event_key FROM tycoon.system_earned_xp WHERE actor_id=%s
        AND (%s::uuid IS NULL OR request_id<>%s)""",(actor,exclude,exclude)).fetchall()}


def active_offers(conn,actor,exclude=None):
    return conn.execute("""SELECT * FROM tycoon.system_offer WHERE actor_id=%s
        AND (status='active' OR completed_request=%s) ORDER BY id""",(actor,exclude)).fetchall()


def event_terms(binding,actor,source,tick,key,track,xp,offer,ordinal,rid,before):
    after,minted,_=advance(before,xp)
    return dict(id=uuid5(binding["campaign_id"],canonical(["earned",actor,track,key])),
        actor_id=actor,track=track,event_key=key,source_id=source,request_id=rid,
        ordinal=ordinal,tick=tick,xp_delta=xp,points_minted=minted,
        before_state=before,after_state=after,offer_id=offer["id"] if offer else None)


def public(row):
    return {**{k:str(v) if isinstance(v,UUID) else v for k,v in row.items()},
            "points_minted":str(int(row["points_minted"]))}


def recognized(conn,actor,exclude=None):
    rows=conn.execute("""SELECT xp_delta,points_minted FROM tycoon.system_earned_xp
        WHERE actor_id=%s AND (%s::uuid IS NULL OR request_id<>%s)""",(actor,exclude,exclude)).fetchall()
    return sum(r["xp_delta"] for r in rows),sum(int(r["points_minted"]) for r in rows)


def emit_crossings(binding,actor,source,tick,crossings,offers,seen,rid,rows,current):
    for key,rank in crossings:
        mkey=canonical([key,rank])
        if ("mastery",mkey) not in seen:
            row=event_terms(binding,actor,source,tick,mkey,"mastery",1,None,len(rows),rid,current)
            rows.append(row)
            current=row["after_state"]
            seen.add(("mastery",mkey))
        for offer in offers:
            p=offer["predicate"]
            okey=str(offer["id"])
            track=offer["kind"]
            if (track,okey) in seen or p!={"kind":"skill_rank","definition_id":key,"rank_id":rank}:
                continue
            if offer["offered_tick"]>tick or (offer["deadline_tick"] is not None and tick>offer["deadline_tick"]):
                continue
            xp=RANK_XP[RANKS.index(offer["rank"])] if track=="mission" else 0
            row=event_terms(binding,actor,source,tick,okey,track,xp,offer,len(rows),rid,current)
            rows.append(row)
            current=row["after_state"]
            seen.add((track,okey))
    return current


def credits(rows,offers,daily_count):
    by_id={r["id"]:r for r in offers}
    result=[]
    ordinal=daily_count
    for row in rows:
        if row["offer_id"] is None:
            continue
        offer=by_id[row["offer_id"]]
        for i in range(offer["reward_quantity"]):
            # Derive stable credit IDs from the recognition, not batch size.
            c=credit_for(row["id"],row["request_id"],row["actor_id"],offer["reward_class"],i)
            c["source_ordinal"]=ordinal
            ordinal+=1
            result.append(c)
    return result


def summary(rows,offers,daily_count):
    return {"events":[public(r) for r in rows],
            "credit_ids":[str(c["id"]) for c in credits(rows,offers,daily_count)]}


class EarnedPlan:
    def __init__(self,conn,binding,request_id,package,projection):
        self.conn,self.binding,self.rid,self.package=conn,binding,request_id,package
        self.actor=None
        self.rows=[]
        c=host_config(package)
        if c is None:
            return
        h=host_read(conn,package,c["actor_id"])
        if h["status"]!="active":
            return
        self.actor=c["actor_id"]
        self.current=projection["after"].copy() if projection and "after" in projection else state(h)
        self.initial=self.current.copy()
        self.offers=active_offers(conn,self.actor)
        self.seen=existing(conn,self.actor)

    def at(self,tick):
        return next((r["after_state"] for r in reversed(self.rows) if r["tick"]<=tick),self.initial)

    def cross(self,actor,source,tick,before,after,defs):
        if actor!=self.actor:
            return
        crossed=[(k,r) for k in sorted(before[0])
                 for r in crossing_ids(defs[k],before[0][k],after[0][k])]
        self.current=emit_crossings(self.binding,actor,source,tick,crossed,self.offers,
                                    self.seen,self.rid,self.rows,self.current)

    def result(self,daily_count):
        if not self.rows:
            return None,None
        conn=self.conn
        rows=self.rows
        def apply():
            for row in rows:
                conn.execute("""INSERT INTO tycoon.system_earned_xp
                    (id,actor_id,track,event_key,source_id,request_id,ordinal,tick,xp_delta,points_minted,
                     before_state,after_state,offer_id)
                    VALUES (%(id)s,%(actor_id)s,%(track)s,%(event_key)s,%(source_id)s,%(request_id)s,
                    %(ordinal)s,%(tick)s,%(xp_delta)s,%(points_minted)s,%(before_state)s,%(after_state)s,%(offer_id)s)""",
                    {**row,"before_state":Jsonb(row["before_state"]),"after_state":Jsonb(row["after_state"])})
                before,after=row["before_state"],row["after_state"]
                for i,n in enumerate(thresholds(int(after["level"]))[int(before["evolution"]):],int(before["evolution"])+1):
                    conn.execute("INSERT INTO tycoon.system_evolution_unlock VALUES (%s,%s,%s,%s,'pending_adapter')",
                                 (self.actor,i,n,self.rid))
                if row["offer_id"] is not None:
                    if conn.execute("""UPDATE tycoon.system_offer SET status='completed',completed_request=%s
                        WHERE id=%s AND status='active'""",(self.rid,row["offer_id"])).rowcount!=1:
                        raise StateError("objective completion conflict")
            for credit in credits(rows,self.offers,daily_count):
                insert_credit(conn,credit)
            s=self.current
            xp=Fraction(s["xp"])
            conn.execute("""UPDATE tycoon.system_host SET xp_n=%s,xp_d=%s,xp_highwater=%s,level=%s,evolution=%s,sp=%s
                WHERE actor_id=%s""",(xp.numerator,xp.denominator,int(s["highwater"]),int(s["level"]),
                                      int(s["evolution"]),int(s["sp"]),self.actor))
        return summary(rows,self.offers,daily_count),apply


def opening_state(conn,package,actor,rid,daily_count):
    from .host_choices import point_balance
    from .host_daily import config as daily_config
    earned,minted=recognized(conn,actor,rid)
    spending=conn.execute("SELECT xp_delta,points_minted FROM tycoon.system_spend_adjustment WHERE actor_id=%s",(actor,)).fetchall()
    xp=Fraction(earned)+sum((Fraction(r["xp_delta"]) for r in spending),Fraction())
    high=minted+sum(int(r["points_minted"]) for r in spending)
    current_minted=conn.execute("SELECT COALESCE(sum(points_minted),0) AS n FROM tycoon.system_earned_xp WHERE request_id=%s",(rid,)).fetchone()["n"]
    points=point_balance(conn,package,actor)-int(current_minted)-daily_count*daily_config(package)["points"]
    level=level_for(high)
    return dict(xp=str(xp),highwater=str(high),level=str(level),evolution=str(len(thresholds(level))),sp=str(points))


def verify(conn,binding,op,package,daily_count):
    c=host_config(package)
    if c is None:
        if "host_earned" in op["receipt"]:
            raise StateError("unexpected host recognition")
        return
    actor=c["actor_id"]
    h=host_read(conn,package,actor)
    rows=conn.execute("SELECT * FROM tycoon.system_earned_xp WHERE request_id=%s ORDER BY ordinal",(op["request_id"],)).fetchall()
    if h["status"]!="active":
        if rows or "host_earned" in op["receipt"]:
            raise StateError("recognition before awakening")
        return
    rid=op["request_id"]
    prog=op["receipt"].get("progression",{})
    apps={a["source_id"]:a for a in prog.get("applications",[]) if a["actor_id"]==actor and a["effect_id"]=="@continuous"}
    defs,_=definitions(package)
    by_source={}
    for r in prog.get("rank_changes",[]):
        if r["source_id"] not in apps or defs[r["definition"]]["kind"]!="skill":
            continue
        order=[x["id"] for x in defs[r["definition"]].get("ranks",())]
        low=order.index(r["before"]) if r["before"] in order else -1
        high=order.index(r["after"]) if r["after"] in order else -1
        if high>low:
            by_source.setdefault(r["source_id"],[]).extend((r["definition"],key) for key in order[low+1:high+1])
    offers=active_offers(conn,actor,rid)
    seen=existing(conn,actor,rid)
    expected=[]
    current=opening_state(conn,package,actor,rid,daily_count)
    for sid,a in apps.items():
        current=emit_crossings(binding,actor,UUID(sid),a["tick"],by_source.get(sid,[]),offers,seen,rid,expected,current)
    if rows!=expected or (op["receipt"].get("host_earned")!=(summary(expected,offers,daily_count) if expected else None)):
        raise StateError("independent earned source verification failed")
    final={**current,"sp":str(int(current["sp"])+daily_count*package.configuration["system"]["daily"]["points"])}
    if state(h)!=final:
        raise StateError("earned host progression reconciliation failed")
    completed={r["id"] for r in conn.execute("SELECT id FROM tycoon.system_offer WHERE completed_request=%s AND status='completed'",(rid,)).fetchall()}
    if completed!={r["offer_id"] for r in expected if r["offer_id"] is not None}:
        raise StateError("objective completion verification failed")
    actual_credits=conn.execute("""SELECT * FROM tycoon.system_draw_credit WHERE source_request=%s
        AND source_ordinal>=%s ORDER BY source_ordinal""",(rid,daily_count)).fetchall()
    if actual_credits!=credits(expected,offers,daily_count):
        raise StateError("objective credit verification failed")
    unlocks=[]
    for r in expected:
        b,a=r["before_state"],r["after_state"]
        unlocks.extend(dict(stage=i,threshold_level=n,status="pending_adapter")
                       for i,n in enumerate(thresholds(int(a["level"]))[int(b["evolution"]):],int(b["evolution"])+1))
    if expected:
        first=int(expected[0]["before_state"]["evolution"])
        actual=conn.execute("""SELECT stage,threshold_level,status FROM tycoon.system_evolution_unlock
            WHERE request_id=%s AND stage>%s ORDER BY stage""",(rid,first)).fetchall()
        if actual!=unlocks:
            raise StateError("earned evolution verification failed")
