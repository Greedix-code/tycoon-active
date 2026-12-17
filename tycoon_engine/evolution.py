"""Configured System stages earned from completed mission/achievement evidence.

Points are derived from authoritative milestones, not a separate editable balance.
Only configured automatic stage effects are supported here; no recursive credit.
"""
from uuid import uuid5

from .persistence import StateError,canonical
from .progression import definitions,text,transition


def config(package):
    if "system" not in package.capabilities:
        return {},()
    cfg=package.configuration["system"].get("evolution",{})
    if not cfg:
        return {},()
    points,stages=cfg["points"],cfg["stages"]
    milestones=package.configuration["system"].get("milestones",{})
    _,effects=definitions(package)
    reserved={r["effect"] for r in package.configuration["progression"].get("breakthroughs",{}).values()}
    if (not points or any(k not in milestones or type(v) is not int or v<=0 for k,v in points.items())
        or sum(points.values())>2**63-1 or not stages):
        raise StateError("invalid evolution points")
    previous=0
    ids=set()
    for stage in stages:
        identity=text(stage["id"])
        if (identity in ids or type(stage["threshold"]) is not int
            or stage["threshold"]<=previous or stage["threshold"]>2**63-1
            or stage["effect"] not in effects or stage["effect"] in reserved
            or stage.get("delivery","automatic")!="automatic"):
            raise StateError("invalid evolution stage")
        previous=stage["threshold"]
        ids.add(identity)
    return points,stages


def completed_points(conn,actor,points,exclude_request=None):
    rows=conn.execute("""SELECT rule_id,updated_request FROM tycoon.milestone
        WHERE actor_id=%s AND status='completed'""",(actor,)).fetchall()
    return sum(points.get(r["rule_id"],0) for r in rows
               if exclude_request is None or r["updated_request"]!=exclude_request)


def stage_ids(stages,points):
    return {s["id"] for s in stages if s["threshold"]<=points}


def public(row):
    return {"actor_id":row["actor_id"],"stage_id":row["stage_id"],
            "source_id":str(row["source_id"]),"milestone_source":str(row["milestone_source"]),
            "tick":row["unlocked_tick"],"points":row["points"]}


def view(conn,package,actor):
    points,stages=config(package)
    total=completed_points(conn,actor,points) if points else 0
    rows=conn.execute("SELECT stage_id FROM tycoon.system_evolution WHERE actor_id=%s",(actor,)).fetchall()
    unlocked={r["stage_id"] for r in rows}
    if unlocked!=stage_ids(stages,total):
        raise StateError("evolution state does not reconcile")
    next_stage=next((s for s in stages if s["threshold"]>total),None)
    return {"points":total,"stages":[s["id"] for s in stages if s["id"] in unlocked],
            "next_threshold":next_stage["threshold"] if next_stage else None}


def unlocked_row(binding,actor,stage,milestone_source,tick,points):
    return dict(actor_id=actor,stage_id=stage["id"],
                source_id=uuid5(binding["campaign_id"],canonical(["evolution",actor,stage["id"]])),
                milestone_source=milestone_source,unlocked_tick=tick,points=points)


class EvolutionPlan:
    def __init__(self,conn,binding,request_id,package):
        self.conn,self.binding,self.request_id,self.package=conn,binding,request_id,package
        self.points,self.stages=config(package)
        self.totals={}
        self.rows=[]

    def complete(self,actor,rule_id,milestone_source,tick,state):
        gained=self.points.get(rule_id,0)
        if not gained:
            return state,[]
        if actor not in self.totals:
            self.totals[actor]=view(self.conn,self.package,actor)["points"]
        previous=self.totals[actor]
        total=previous+gained
        self.totals[actor]=total
        writes=[]
        for stage in self.stages:
            if previous<stage["threshold"]<=total:
                row=unlocked_row(self.binding,actor,stage,milestone_source,tick,total)
                identity=row["source_id"]
                after,ranks=transition(self.package,state,stage["effect"],identity,tick)
                writes.append((actor,stage["effect"],identity,tick,state,after,ranks))
                state=after
                self.rows.append(row)
        return state,writes

    def apply(self):
        with self.conn.cursor() as cur:
            cur.executemany("""INSERT INTO tycoon.system_evolution
                (actor_id,stage_id,source_id,milestone_source,unlocked_request,unlocked_tick,points)
                VALUES (%s,%s,%s,%s,%s,%s,%s)""",
                [(r["actor_id"],r["stage_id"],r["source_id"],r["milestone_source"],
                  self.request_id,r["unlocked_tick"],r["points"]) for r in self.rows])


def verify(conn,binding,op,package,completions,summary):
    """Rebuild stage crossings from verified milestone completions in source order."""
    points,stages=config(package)
    totals={}
    expected=[]
    effects={}
    for actor,rule_id,source,tick in completions:
        gained=points.get(rule_id,0)
        if not gained:
            continue
        if actor not in totals:
            totals[actor]=completed_points(conn,actor,points,op["request_id"])
        previous=totals[actor]
        total=previous+gained
        totals[actor]=total
        for stage in stages:
            if previous<stage["threshold"]<=total:
                row=unlocked_row(binding,actor,stage,source,tick,total)
                expected.append(row)
                effects[row["source_id"]]=stage["effect"]
    key=lambda r:(r["actor_id"],r["stage_id"])
    actual=conn.execute("SELECT * FROM tycoon.system_evolution WHERE unlocked_request=%s",
                        (op["request_id"],)).fetchall()
    if (sorted(map(public,actual),key=key)!=sorted(map(public,expected),key=key)
        or list(map(public,expected))!=summary.get("evolution",[])):
        raise StateError("evolution verification failed")
    children=[]
    for row in expected:
        identity=row["source_id"]
        applied=conn.execute("SELECT * FROM tycoon.progression_application WHERE source_id=%s",(identity,)).fetchone()
        if (not applied or applied["request_id"]!=op["request_id"]
            or applied["actor_id"]!=row["actor_id"] or applied["tick"]!=row["unlocked_tick"]
            or applied["effect_id"]!=effects[identity]):
            raise StateError("evolution delivery verification failed")
        children.append({"actor_id":row["actor_id"],"effect_id":effects[identity],
                         "source_id":str(identity),"tick":row["unlocked_tick"]})
    for actor,total in totals.items():
        if view(conn,package,actor)["points"]!=total:
            raise StateError("evolution points verification failed")
    return children
