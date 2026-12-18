"""Independent agenda and conflict checks at configured fictional boundaries.

Only persistent actor beliefs, grievances and campaign profiles determine
eligible developments. No character power, assets or player-relative scaling.
Creative directives are durable; configured immediate obligations stop time.
"""
from dataclasses import dataclass
from uuid import UUID,uuid5

from psycopg.types.json import Jsonb

from .persistence import Context,StateError,canonical
from .rng import RandomPlan,verify_draws,validate_choices
from .time_store import _payload


def text(value):
    if not isinstance(value,str) or not value.strip():
        raise StateError("invalid world identity or fact")
    return value


def integer(value):
    if type(value) is not int or not 0<=value<=2**63-1:
        raise StateError("invalid world integer")
    return value


def config(package):
    package.require("world")
    cfg=package.configuration["world"]
    text(cfg["period"])
    actors=cfg["actors"]
    for identity,actor in actors.items():
        text(identity)
        text(actor["name"])
        text(actor["motive"])
    for key,p in cfg.get("agendas",{}).items():
        text(key)
        if not integer(p["goal"]) or not integer(p["increment"]):
            raise StateError("invalid agenda terms")
        text(p["opportunity"])
    for key,p in cfg.get("conflicts",{}).items():
        text(key)
        maximum=integer(p["max_stage"])
        choices=[]
        for outcome,o in sorted(p["outcomes"].items()):
            if outcome in ("@none","@pending"):
                raise StateError("reserved director outcome")
            choices.append([outcome,o["weight"]])
            allowed=o["stages"]
            if (not allowed or len(set(allowed))!=len(allowed)
                or any(integer(v)>maximum for v in allowed)
                or integer(o["next_stage"])>maximum
                or o.get("visibility","gm") not in ("gm","player")):
                raise StateError("invalid conflict stage or visibility")
            integer(o.get("min_grievance",0))
            for k,v in o.get("requires",{}).items():
                text(k)
                text(v)
            if type(o.get("blocking",False)) is not bool or (o.get("blocking") and "directive" not in o):
                raise StateError("invalid blocking directive")
            if "directive" in o:
                text(o["directive"])
            elif any(v!=o["next_stage"] for v in allowed):
                raise StateError("stage change requires a directive")
        validate_choices(choices)
    return cfg


def relevant_beliefs(conn,actor,profile):
    keys=sorted({k for o in profile["outcomes"].values() for k in o.get("requires",{})})
    if not keys:
        return {}
    return {r["fact_id"]:{"belief":r["belief"],"provenance":r["provenance"]}
            for r in conn.execute("""SELECT fact_id,belief,provenance FROM tycoon.actor_belief
                WHERE actor_id=%s AND fact_id=ANY(%s)""",(actor,keys)).fetchall()}


def candidates(profile,inputs):
    if inputs["pending"]:
        return []
    return [[key,o["weight"]] for key,o in sorted(profile["outcomes"].items())
            if inputs["stage"] in o["stages"]
            and inputs["grievance"]>=o.get("min_grievance",0)
            and all(inputs["beliefs"].get(k,{}).get("belief")==v
                    for k,v in o.get("requires",{}).items())]


def check_id(binding,tension,tick):
    return uuid5(binding["campaign_id"],canonical(["world_check",tension,tick]))


def directive(cfg,tension,outcome,tick,identity):
    if not outcome or "directive" not in outcome:
        return None
    return {"id":str(identity),"tension_id":tension["id"],
            "actor_id":tension["actor_id"],"target_id":tension["target_id"],
            "motive":cfg["actors"][tension["actor_id"]]["motive"],
            "intent":outcome["directive"],"stage":outcome["next_stage"],
            "tick":tick,"visibility":outcome.get("visibility","gm"),
            "blocking":outcome.get("blocking",False)}


def checked(row):
    return {"id":str(row["id"]),"tension_id":row["tension_id"],"tick":row["tick"],
            "outcome":row["outcome"],"stage_after":row["stage_after"],"directive":row["directive"]}


def agenda_terms(cfg,rows):
    for row in rows:
        p=cfg.get("agendas",{}).get(row["profile"])
        if row["actor_id"] not in cfg["actors"] or not p or row["progress"]>p["goal"]:
            raise StateError("invalid world agenda binding")
        yield row,p


def tension_terms(cfg,rows):
    for row in rows:
        p=cfg.get("conflicts",{}).get(row["profile"])
        if (row["actor_id"] not in cfg["actors"] or row["target_id"] not in cfg["actors"]
            or not p or row["stage"]>p["max_stage"]):
            raise StateError("invalid world tension binding")
        yield row,p


class WorldTimeline:
    """One in-memory plan per authorized time segment; no speculative draws."""
    def __init__(self,conn,binding,request_id,package,reactive=None):
        self.conn,self.binding,self.request_id=conn,binding,request_id
        self.cfg=config(package)
        self.reactive=reactive
        self.ticks=[]
        self.checks=[]
        self.rng=None
        rows=conn.execute("SELECT * FROM tycoon.world_tension WHERE id NOT IN (SELECT receipt->>\'world_id\' FROM tycoon.operation WHERE verified AND receipt->>\'kind\'=\'retire_world_record\' AND receipt->>\'record_type\'=\'tension\') ORDER BY id").fetchall() if reactive is None else [reactive["tension"]]
        self.tensions={r["id"]:r for r in rows}
        self.profiles={r["id"]:p for r,p in tension_terms(self.cfg,rows)}
        pending=conn.execute("""SELECT tension_id,directive FROM tycoon.world_check
            WHERE directive IS NOT NULL AND resolved_request IS NULL""").fetchall()
        self.pending={r["tension_id"]:r["directive"] for r in pending}
        self.beliefs={i:relevant_beliefs(conn,r["actor_id"],self.profiles[i]) for i,r in self.tensions.items()}
        if reactive is not None:
            self.beliefs[reactive["tension"]["id"]]=reactive["beliefs"]

    def step(self,tick):
        if self.ticks and tick<=self.ticks[-1]:
            raise StateError("world period already processed")
        self.ticks.append(tick)
        for i,row in sorted(self.tensions.items()):
            if row["last_check"] is not None and row["last_check"]>=tick:
                raise StateError("world check cursor already settled")
            p=self.profiles[i]
            inputs={"stage":row["stage"],"grievance":row["grievance"],"beliefs":self.beliefs[i],
                    "pending":i in self.pending,"profile":row["profile"]}
            choices=candidates(p,inputs)
            identity=check_id(self.binding,i,tick)
            if choices:
                if self.rng is None:
                    self.rng=RandomPlan(self.conn,self.binding["campaign_id"],self.request_id)
                selected=self.rng.draw(identity,"world.conflict",i,choices)
                outcome=p["outcomes"][selected]
            else:
                selected="@pending" if inputs["pending"] else "@none"
                outcome=None
            after=outcome["next_stage"] if outcome else row["stage"]
            d=directive(self.cfg,row,outcome,tick,identity)
            if d:
                self.pending[i]=d
            self.checks.append(dict(id=identity,tension_id=i,tick=tick,request_id=self.request_id,
                                    inputs=inputs,outcome=selected,stage_after=after,directive=d))
            self.tensions[i]={**row,"stage":after,"last_check":tick}

    def blocking(self):
        return min((d["id"] for d in self.pending.values() if d["blocking"]),default=None)

    def result(self):
        if not self.ticks:
            return None,None
        agendas=[]
        ticks=self.ticks
        conn=self.conn
        for row,p in agenda_terms(self.cfg,conn.execute("SELECT * FROM tycoon.world_agenda WHERE id NOT IN (SELECT receipt->>\'world_id\' FROM tycoon.operation WHERE verified AND receipt->>\'kind\'=\'retire_world_record\' AND receipt->>\'record_type\'=\'agenda\') ORDER BY id").fetchall() if self.reactive is None else []):
            start=row["progress"]
            end=min(p["goal"],start+len(ticks)*p["increment"])
            if end!=start:
                reached=(p["goal"]-start+p["increment"]-1)//p["increment"]
                agendas.append({"id":row["id"],"before":start,"after":end,
                    "opportunity":p["opportunity"] if end==p["goal"] else None,
                    "completed_tick":ticks[reached-1] if end==p["goal"] else None})
        summary={"agendas":agendas,"checks":[checked(r) for r in self.checks]}
        def apply():
            if self.rng is not None:
                self.rng.apply()
            with conn.cursor() as cur:
                cur.executemany("UPDATE tycoon.world_agenda SET progress=%s WHERE id=%s",
                                [(r["after"],r["id"]) for r in agendas])
                cur.executemany("UPDATE tycoon.world_tension SET stage=%s,last_check=%s WHERE id=%s",
                                [(r["stage"],r["last_check"],i) for i,r in sorted(self.tensions.items())])
                cur.executemany("""INSERT INTO tycoon.world_check
                    (id,tension_id,tick,request_id,inputs,outcome,stage_after,directive)
                    VALUES (%(id)s,%(tension_id)s,%(tick)s,%(request_id)s,%(inputs)s,
                            %(outcome)s,%(stage_after)s,%(directive)s)""",
                    [{**r,"inputs":Jsonb(r["inputs"]),"directive":Jsonb(r["directive"]) if r["directive"] else None}
                     for r in self.checks])
        return summary,apply


def plan(conn,binding,request_id,ticks,package,*,reactive=None):
    timeline=WorldTimeline(conn,binding,request_id,package,reactive)
    for tick in sorted(set(ticks)):
        timeline.step(tick)
    return timeline.result()


def verify(conn,binding,op,ticks,package,*,reactive_id=None):
    cfg=config(package)
    ticks=sorted(set(ticks))
    summary=op["receipt"].get("world")
    if not summary:
        raise StateError("missing world settlement")
    rows=conn.execute("SELECT * FROM tycoon.world_tension WHERE id NOT IN (SELECT receipt->>\'world_id\' FROM tycoon.operation WHERE verified AND receipt->>\'kind\'=\'retire_world_record\' AND receipt->>\'record_type\'=\'tension\') ORDER BY id").fetchall() if reactive_id is None else conn.execute("SELECT * FROM tycoon.world_tension WHERE id=%s",(reactive_id,)).fetchall()
    tensions=dict((r["id"],r) for r in rows)
    profiles=dict((r["id"],p) for r,p in tension_terms(cfg,rows))
    checks=conn.execute("SELECT * FROM tycoon.world_check WHERE request_id=%s ORDER BY tick,tension_id",
                        (op["request_id"],)).fetchall()
    if ([(r["tick"],r["tension_id"]) for r in checks]!=[(t,i) for t in ticks for i in sorted(tensions)]
        or [checked(r) for r in checks]!=summary["checks"]):
        raise StateError("world check verification failed")
    draws=verify_draws(conn,binding["campaign_id"],op["request_id"])
    if reactive_id is None:
        draws={k:v for k,v in draws.items() if v["stream"]=="world.conflict"}
    consumed=set()
    previous={}
    for row in checks:
        i,tick=row["tension_id"],row["tick"]
        tension,p=tensions[i],profiles[i]
        inputs=row["inputs"]
        if i not in previous:
            prior=conn.execute("""SELECT stage_after FROM tycoon.world_check
                WHERE tension_id=%s AND tick<%s ORDER BY tick DESC LIMIT 1""",(i,tick)).fetchone()
            prior_pending=conn.execute("""SELECT 1 FROM tycoon.world_check
                WHERE tension_id=%s AND tick<%s AND directive IS NOT NULL AND resolved_request IS NULL""",
                (i,tick)).fetchone()
            stage=prior["stage_after"] if prior else inputs["stage"]
            pending=bool(prior_pending)
        else:
            stage,pending=previous[i]
        expected_inputs={"stage":stage,"grievance":tension["grievance"],
            "beliefs":relevant_beliefs(conn,tension["actor_id"],p),"pending":pending,"profile":tension["profile"]}
        if inputs!=expected_inputs or row["id"]!=check_id(binding,i,tick) or row["resolved_request"] is not None:
            raise StateError("world context verification failed")
        choices=candidates(p,inputs)
        if choices:
            draw=draws.get(row["id"])
            if (not draw or draw["choices"]!=choices or draw["stream"]!="world.conflict"
                or draw["purpose"]!=i or draw["selected"]!=row["outcome"]):
                raise StateError("director selection verification failed")
            consumed.add(row["id"])
            outcome=p["outcomes"][row["outcome"]]
        else:
            if row["outcome"]!=("@pending" if pending else "@none"):
                raise StateError("unjustified director outcome")
            outcome=None
        after=outcome["next_stage"] if outcome else stage
        d=directive(cfg,tension,outcome,tick,row["id"])
        if row["stage_after"]!=after or row["directive"]!=d:
            raise StateError("director directive verification failed")
        previous[i]=(after,pending or d is not None)
    if consumed!=set(draws) or any(r["last_check"]!=ticks[-1] or r["stage"]!=previous[i][0]
                                    for i,r in tensions.items()):
        raise StateError("world cursor verification failed")
    agenda_rows=conn.execute("SELECT * FROM tycoon.world_agenda WHERE id NOT IN (SELECT receipt->>\'world_id\' FROM tycoon.operation WHERE verified AND receipt->>\'kind\'=\'retire_world_record\' AND receipt->>\'record_type\'=\'agenda\') ORDER BY id").fetchall() if reactive_id is None else []
    changes={r["id"]:r for r in summary["agendas"]}
    for row,p in agenda_terms(cfg,agenda_rows):
        change=changes.pop(row["id"],None)
        if change:
            before=change["before"]
            after=min(p["goal"],before+len(ticks)*p["increment"])
            reached=(p["goal"]-before+p["increment"]-1)//p["increment"]
            expected={"id":row["id"],"before":before,"after":after,
                      "opportunity":p["opportunity"] if after==p["goal"] else None,
                      "completed_tick":ticks[reached-1] if after==p["goal"] else None}
            if not 0<=before<after or expected!=change or row["progress"]!=after:
                raise StateError("agenda verification failed")
        elif row["progress"]!=p["goal"]:
            raise StateError("missing agenda progress")
    if changes:
        raise StateError("unknown agenda settlement")


@dataclass(frozen=True)
class ManifestDirective:
    context: Context
    directive_id: UUID
    fact: str
    authority_ref: str

    def payload(self):
        if not isinstance(self.directive_id,UUID) or len(text(self.fact))>4000:
            raise StateError("invalid directive manifestation")
        return _payload(self,"manifest_directive",directive_id=str(self.directive_id),fact=self.fact)


def plan_manifestation(conn,binding,request,package):
    package.require("world")
    row=conn.execute("SELECT * FROM tycoon.world_check WHERE id=%s",(request.directive_id,)).fetchone()
    if not row or row["directive"] is None or row["resolved_request"] is not None:
        raise StateError("directive not awaiting manifestation")
    pending=conn.execute("SELECT id,kind FROM tycoon.time_pending").fetchone()
    if pending and (pending["kind"]!="world" or pending["id"]!="world:"+str(request.directive_id)):
        raise StateError("resolve other pending requirement first")
    details={"kind":"world_manifestation","directive":row["directive"],"fact":request.fact}
    def apply():
        conn.execute("UPDATE tycoon.world_check SET manifestation=%s,resolved_request=%s WHERE id=%s",
                     (request.fact,request.context.request_id,request.directive_id))
    return binding["tick"],True,details,apply


def verify_manifestation(conn,binding,op,data,package):
    row=conn.execute("SELECT * FROM tycoon.world_check WHERE id=%s",(UUID(data["directive_id"]),)).fetchone()
    if (not row or row["resolved_request"]!=op["request_id"] or row["manifestation"]!=data["fact"]
        or row["manifestation"]!=op["receipt"]["fact"] or row["directive"]!=op["receipt"]["directive"]):
        raise StateError("directive manifestation verification failed")


def view(conn,package,visibility,limit):
    cfg=config(package)
    if visibility not in ("gm","player") or type(limit) is not int or not 1<=limit<=100:
        raise StateError("invalid world view")
    rows=conn.execute("""SELECT directive,manifestation FROM tycoon.world_check
        WHERE directive IS NOT NULL AND (%s='gm' OR directive->>'visibility'='player')
        ORDER BY (resolved_request IS NULL) DESC,tick DESC,id LIMIT %s""",(visibility,limit+1)).fetchall()
    result={"directives":rows[:limit],"truncated":len(rows)>limit}
    if visibility=="gm":
        result["agendas"]=[{"id":r["id"],"actor_id":r["actor_id"],"progress":r["progress"],"goal":p["goal"]}
                           for r,p in agenda_terms(cfg,conn.execute("SELECT * FROM tycoon.world_agenda WHERE id NOT IN (SELECT receipt->>\'world_id\' FROM tycoon.operation WHERE verified AND receipt->>\'kind\'=\'retire_world_record\' AND receipt->>\'record_type\'=\'agenda\') ORDER BY id").fetchall())]
    return result


# Immutable world actor definitions share the existing verified operation journal.
# Their motives are GM-only, just like installed world actor profiles.
def actor_record(package,data):
    cfg=config(package)
    actor=actor_terms(data)
    if actor["id"] in cfg["actors"]:
        raise StateError("world actor already registered")
    return actor


def actor_terms(data):
    actor={"id":text(data["actor_id"]),"name":text(data["name"]),
           "motive":text(data["motive"])}
    if len(actor["id"])>200 or len(actor["name"])>200 or len(actor["motive"])>4000:
        raise StateError("invalid world actor definition")
    return actor


def runtime_actors(conn,package):
    if "world" not in package.capabilities:
        return package
    import json
    from dataclasses import replace
    from .modules import _freeze
    cfg=package.configuration["world"]
    actors=dict(cfg["actors"])
    agendas=dict(cfg.get("agendas",{}))
    conflicts=dict(cfg.get("conflicts",{}))
    rows=conn.execute("""SELECT payload,receipt FROM tycoon.operation
        WHERE verified AND receipt->>'kind' IN ('runtime_world_actor','register_world_agenda','register_world_tension')
        ORDER BY result_revision,request_id""").fetchall()
    for row in rows:
        data=json.loads(row["payload"])
        if data["kind"]=="register_world_tension":
            terms=conflict_profile_terms(data)
            if terms is not None:
                if data["profile"] in conflicts or row["receipt"].get("conflict_profile")!=terms:
                    raise StateError("runtime conflict profile journal mismatch")
                conflicts[data["profile"]]=_freeze(terms)
            continue
        if data["kind"]=="register_world_agenda":
            terms=agenda_profile_terms(data)
            if terms is not None:
                if data["profile"] in agendas or row["receipt"].get("agenda_profile")!=terms:
                    raise StateError("runtime agenda profile journal mismatch")
                agendas[data["profile"]]=_freeze(terms)
            continue
        actor=actor_terms(data)
        identity=actor["id"]
        if (data["kind"]!="register_world_actor" or identity in actors
            or row["receipt"].get("world_actor")!=actor):
            raise StateError("runtime world actor journal mismatch")
        actors[identity]=_freeze({"name":actor["name"],"motive":actor["motive"]})
    if not rows:
        return package
    return replace(package,configuration={**package.configuration,
        "world":{**cfg,"actors":actors,"agendas":agendas,"conflicts":conflicts}})


@dataclass(frozen=True)
class RegisterWorldActor:
    context: Context
    actor_id: str
    name: str
    motive: str
    authority_ref: str

    def payload(self):
        fields=dict(actor_id=self.actor_id,name=self.name,motive=self.motive)
        actor_terms(fields)
        return _payload(self,"register_world_actor",**fields)


def plan_actor(conn,binding,request,package):
    import json
    actor=actor_record(package,json.loads(request.payload()))
    return binding["tick"],True,{"kind":"runtime_world_actor","world_actor":actor},lambda:None


def verify_actor(conn,binding,op,data,package):
    actor=actor_record(package,data)
    if (op["receipt"].get("kind")!="runtime_world_actor"
        or op["receipt"].get("world_actor")!=actor):
        raise StateError("runtime world actor verification failed")


@dataclass(frozen=True)
class RegisterWorldAgenda:
    context: Context
    agenda_id: str
    actor_id: str
    profile: str
    authority_ref: str

    goal: int | None = None
    increment: int | None = None
    opportunity: str | None = None

    def payload(self):
        fields=dict(agenda_id=text(self.agenda_id),actor_id=text(self.actor_id),profile=text(self.profile))
        if any(v is not None for v in (self.goal,self.increment,self.opportunity)):
            fields.update(goal=self.goal,increment=self.increment,opportunity=self.opportunity)
            agenda_profile_terms(fields)
        return _payload(self,"register_world_agenda",**fields)


def agenda_profile_terms(data):
    if not any(k in data for k in ("goal","increment","opportunity")):
        return None
    goal=integer(data.get("goal"))
    increment=integer(data.get("increment"))
    opportunity=text(data.get("opportunity"))
    if not goal or not increment or len(opportunity)>4000:
        raise StateError("invalid runtime agenda profile")
    return dict(goal=goal,increment=increment,opportunity=opportunity)


def agenda_record(package,data):
    row={"id":text(data["agenda_id"]),"actor_id":text(data["actor_id"]),
         "profile":text(data["profile"]),"progress":0}
    if any(len(row[k])>200 for k in ("id","actor_id","profile")):
        raise StateError("invalid agenda identity")
    cfg=config(package)
    terms=agenda_profile_terms(data)
    if terms is not None:
        if row["profile"] in cfg.get("agendas",{}):
            raise StateError("agenda profile already registered")
        cfg={**cfg,"agendas":{**cfg.get("agendas",{}),row["profile"]:terms}}
    list(agenda_terms(cfg,[row]))
    return row


def plan_agenda(conn,binding,request,package):
    import json
    row=agenda_record(package,json.loads(request.payload()))
    if conn.execute("SELECT 1 FROM tycoon.world_agenda WHERE id=%s",(row["id"],)).fetchone():
        raise StateError("world agenda already registered")
    def apply():
        conn.execute("INSERT INTO tycoon.world_agenda(id,actor_id,profile,progress) VALUES (%s,%s,%s,%s)",
                     (row["id"],row["actor_id"],row["profile"],row["progress"]))
    return binding["tick"],True,{"kind":"register_world_agenda","world_agenda":row,"agenda_profile":agenda_profile_terms(json.loads(request.payload()))},apply


def verify_agenda(conn,binding,op,data,package):
    expected=agenda_record(package,data)
    actual=conn.execute("SELECT * FROM tycoon.world_agenda WHERE id=%s",(expected["id"],)).fetchone()
    if (actual!=expected or op["receipt"].get("world_agenda")!=expected
        or op["receipt"].get("agenda_profile")!=agenda_profile_terms(data)):
        raise StateError("world agenda verification failed")


@dataclass(frozen=True)
class RegisterWorldTension:
    context: Context
    tension_id: str
    actor_id: str
    target_id: str
    profile: str
    grievance: int
    authority_ref: str

    conflict_profile: dict | None = None

    def payload(self):
        fields=dict(tension_id=text(self.tension_id),actor_id=text(self.actor_id),
                    target_id=text(self.target_id),profile=text(self.profile),grievance=integer(self.grievance))
        if self.conflict_profile is not None:
            fields["conflict_profile"]=self.conflict_profile
            conflict_profile_terms(fields)
        return _payload(self,"register_world_tension",**fields)


def conflict_profile_terms(data):
    terms=data.get("conflict_profile")
    if terms is None:
        return None
    if not isinstance(terms,dict) or set(terms)!={"max_stage","outcomes"}:
        raise StateError("invalid conflict profile")
    integer(terms["max_stage"])
    outcomes=terms["outcomes"]
    if not isinstance(outcomes,dict) or not outcomes:
        raise StateError("invalid conflict outcomes")
    for key,outcome in outcomes.items():
        text(key)
        if (not isinstance(outcome,dict) or not {"weight","stages","next_stage"}<=set(outcome)
            or set(outcome)-{"weight","stages","next_stage","min_grievance","requires","directive","visibility","blocking"}
            or not isinstance(outcome["stages"],list) or not isinstance(outcome.get("requires",{}),dict)):
            raise StateError("invalid conflict outcome terms")
    return terms


def tension_record(package,data):
    row=dict(id=text(data["tension_id"]),actor_id=text(data["actor_id"]),
             target_id=text(data["target_id"]),profile=text(data["profile"]),
             grievance=integer(data["grievance"]),stage=0,last_check=None)
    if row["actor_id"]==row["target_id"] or any(len(row[k])>200 for k in ("id","actor_id","target_id","profile")):
        raise StateError("invalid world tension identity")
    cfg=config(package)
    terms=conflict_profile_terms(data)
    if terms is not None:
        if row["profile"] in cfg.get("conflicts",{}):
            raise StateError("conflict profile already registered")
        from dataclasses import replace
        cfg=config(replace(package,configuration={**package.configuration,
            "world":{**cfg,"conflicts":{**cfg.get("conflicts",{}),row["profile"]:terms}}}))
    list(tension_terms(cfg,[row]))
    return row


def plan_tension(conn,binding,request,package):
    import json
    row=tension_record(package,json.loads(request.payload()))
    if conn.execute("SELECT 1 FROM tycoon.world_tension WHERE id=%s",(row["id"],)).fetchone():
        raise StateError("world tension already registered")
    def apply():
        conn.execute("""INSERT INTO tycoon.world_tension(id,actor_id,target_id,profile,grievance,stage,last_check)
                     VALUES (%(id)s,%(actor_id)s,%(target_id)s,%(profile)s,%(grievance)s,%(stage)s,%(last_check)s)""",row)
    return binding["tick"],True,{"kind":"register_world_tension","world_tension":row,"conflict_profile":conflict_profile_terms(json.loads(request.payload()))},apply


def verify_tension(conn,binding,op,data,package):
    expected=tension_record(package,data)
    actual=conn.execute("SELECT * FROM tycoon.world_tension WHERE id=%s",(expected["id"],)).fetchone()
    if (actual!=expected or op["receipt"].get("world_tension")!=expected
        or op["receipt"].get("conflict_profile")!=conflict_profile_terms(data)):
        raise StateError("world tension verification failed")


def retired(conn,record_type,identity):
    return bool(conn.execute("""SELECT 1 FROM tycoon.operation WHERE verified
        AND receipt->>'kind'='retire_world_record' AND receipt->>'record_type'=%s
        AND receipt->>'world_id'=%s""",(record_type,identity)).fetchone())


@dataclass(frozen=True)
class RetireWorldRecord:
    context: Context
    record_type: str
    world_id: str
    reason: str
    authority_ref: str

    def payload(self):
        if self.record_type not in ("agenda","tension") or len(text(self.reason))>4000:
            raise StateError("invalid world retirement")
        return _payload(self,"retire_world_record",record_type=self.record_type,
                        world_id=text(self.world_id),reason=self.reason)


def retirement_terms(conn,package,data):
    package.require("world")
    kind=data["record_type"]
    identity=text(data["world_id"])
    if kind not in ("agenda","tension") or retired(conn,kind,identity):
        raise StateError("invalid or retired world record")
    query=("SELECT 1 FROM tycoon.world_agenda WHERE id=%s" if kind=="agenda"
           else "SELECT 1 FROM tycoon.world_tension WHERE id=%s")
    if not conn.execute(query,(identity,)).fetchone():
        raise StateError("unknown world record")
    if kind=="tension" and conn.execute("""SELECT 1 FROM tycoon.world_check
        WHERE tension_id=%s AND directive IS NOT NULL AND resolved_request IS NULL""",(identity,)).fetchone():
        raise StateError("manifest outstanding directive before retirement")
    return {"kind":"retire_world_record","record_type":kind,"world_id":identity,
            "reason":text(data["reason"])}


def plan_retirement(conn,binding,request,package):
    import json
    return binding["tick"],True,retirement_terms(conn,package,json.loads(request.payload())),lambda:None


def verify_retirement(conn,binding,op,data,package):
    expected=retirement_terms(conn,package,data)
    if any(op["receipt"].get(k)!=v for k,v in expected.items()):
        raise StateError("world retirement verification failed")
