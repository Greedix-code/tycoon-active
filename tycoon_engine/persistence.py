"""Internal persistence foundation. No exposed MCP mutation or runtime initialization."""
from dataclasses import dataclass
from hashlib import sha256
from secrets import token_bytes
import json
from uuid import UUID

import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

from . import ENGINE_VERSION


class StateError(RuntimeError):
    pass


class AuthorityError(StateError):
    """Explicit authorization denial, never a verified operation outcome."""


def canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)


def digest(value):
    return sha256(value.encode("utf-8")).hexdigest()


@dataclass(frozen=True)
class Context:
    campaign_id: UUID
    generation: int
    revision: int
    request_id: UUID


def _payload(request, kind, **terms):
    c=request.context
    if not isinstance(c.campaign_id,UUID) or not isinstance(c.request_id,UUID):
        raise StateError("invalid identity")
    if type(c.generation) is not int or c.generation<1 or type(c.revision) is not int or c.revision<0:
        raise StateError("invalid context")
    if not isinstance(request.authority_ref,str) or not request.authority_ref.strip():
        raise StateError("authority reference required")
    return canonical({"kind":kind,"campaign_id":str(c.campaign_id),"request_id":str(c.request_id),
                      "generation":c.generation,"expected_revision":c.revision,
                      "authority_ref":request.authority_ref,**terms})


@dataclass(frozen=True)
class RecordFact:
    context: Context
    fact: str
    visibility: str
    authority_ref: str

    def payload(self):
        if not isinstance(self.fact, str) or not self.fact.strip():
            raise StateError("fact required")
        if self.visibility not in ("gm", "player"):
            raise StateError("invalid visibility")
        return _payload(self,"record_fact",fact=self.fact,visibility=self.visibility)


def initialize_campaign(owner_dsn, campaign_id, package, *, isolated_development=False):
    """Atomic administrative initialization from a pinned data-only module."""
    from .initialization import populate
    development_only=package.configuration.get("time",{}).get("development_only",False)
    if type(development_only) is not bool or type(isolated_development) is not bool:
        raise StateError("invalid initialization scope")
    if development_only and not isolated_development:
        raise StateError("development-only package cannot initialize a live campaign")
    if not isinstance(campaign_id, UUID):
        raise StateError("invalid campaign identity")
    with psycopg.connect(owner_dsn, row_factory=dict_row) as conn:
        conn.execute("""INSERT INTO tycoon.campaign
            (campaign_id,module_id,module_version,module_digest,engine_version,schema_version)
            VALUES (%s,%s,%s,%s,%s,2)""",
            (campaign_id, package.module_id, package.module_version, package.digest, ENGINE_VERSION))
        conn.execute("INSERT INTO tycoon.rng_seed VALUES (%s,'hmac-sha256-v1',%s)",
                     (campaign_id,token_bytes(32)))
        populate(conn,campaign_id,package)


def operation_opening_tick(conn,binding,op):
    prior=conn.execute("""SELECT receipt->>'tick' AS tick FROM tycoon.operation
        WHERE generation=%s AND result_revision=%s AND result_revision>base_revision AND verified""",
        (op["generation"],op["base_revision"])).fetchone()
    if prior:
        return int(prior["tick"])
    if (op["generation"]==binding["generation"] and
        op["base_revision"]==binding["generation_start_revision"]):
        return binding["generation_start_tick"]
    raise StateError("operation opening time unavailable")


class CampaignStore:
    def __init__(self, runtime_dsn, campaign_id, package):
        self._dsn = runtime_dsn
        self._campaign = campaign_id
        self._package = package

    def _connect(self):
        return psycopg.connect(self._dsn, row_factory=dict_row)

    def _binding(self, conn, lock=False):
        row = conn.execute("SELECT * FROM tycoon.campaign" + (" FOR UPDATE" if lock else "")).fetchone()
        expected = (self._campaign, self._package.module_id, self._package.module_version,
                    self._package.digest, ENGINE_VERSION, 2)
        if row is None or tuple(row[k] for k in ("campaign_id","module_id","module_version",
                 "module_digest","engine_version","schema_version")) != expected:
            raise StateError("campaign binding mismatch")
        return row

    @staticmethod
    def _readonly(conn):
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")

    def load(self, *, visibility="gm", limit=20):
        if visibility not in ("gm", "player") or type(limit) is not int or not 1 <= limit <= 100:
            raise StateError("invalid view")
        with self._connect() as conn:
            self._readonly(conn)
            s = self._binding(conn)
            rows = conn.execute("""SELECT f.fact_id,f.tick,f.fact,f.visibility
                FROM tycoon.narrative_fact f JOIN tycoon.operation o ON o.request_id=f.fact_id
                WHERE o.verified AND (%s='gm' OR f.visibility='player')
                ORDER BY o.result_revision DESC LIMIT %s""", (visibility,limit+1)).fetchall()
            return {"campaign_id":str(self._campaign),"generation":s["generation"],
                    "revision":s["revision"],"tick":s["tick"],"module_id":s["module_id"],
                    "verification_pending":s["verification_required"] is not None,
                    "facts":[{**r,"fact_id":str(r["fact_id"])} for r in rows[:limit]],
                    "truncated":len(rows)>limit}

    @staticmethod
    def _receipt(campaign_id, generation, revision, tick, request_id, fact, visibility):
        return {"campaign_id":str(campaign_id),"generation":generation,"revision":revision,
                "tick":tick,"request_id":str(request_id),"fact_id":str(request_id),
                "fact":fact,"visibility":visibility}

    # Internal fixture store remains trusted-only. The authorized subclass
    # supplies transaction-bound principal checks and durable audit linkage.
    def _authorize(self,conn,data):
        pass

    def _record_principal(self,conn,request_id):
        pass

    def _authorize_replay(self,conn,request_id):
        pass

    def _authorize_verification(self,conn,op,data):
        pass

    def _commit(self, request, planner, *, resume_pending=False):
        payload = request.payload()
        c = request.context
        with self._connect() as conn:
            s = self._binding(conn, lock=True)
            if c.campaign_id != self._campaign or c.generation != s["generation"]:
                raise StateError("context binding mismatch")
            self._authorize(conn,json.loads(payload))
            op = conn.execute("SELECT * FROM tycoon.operation WHERE request_id=%s",(c.request_id,)).fetchone()
            if op:
                self._authorize_replay(conn,c.request_id)
                if op["generation"] != c.generation or op["payload"] != payload or op["payload_hash"] != digest(payload):
                    raise StateError("request identity conflict")
                return
            if s["verification_required"] is not None:
                raise StateError("verification required")
            if c.revision != s["revision"]:
                raise StateError("stale context")
            if not resume_pending and conn.execute("SELECT 1 FROM tycoon.time_pending").fetchone():
                raise StateError("resolve pending requirement first")
            tick,changed,details,apply=planner(conn,s)
            revision=c.revision+int(changed)
            receipt={"campaign_id":str(c.campaign_id),"generation":c.generation,"revision":revision,
                     "tick":tick,"request_id":str(c.request_id),**details}
            conn.execute("""INSERT INTO tycoon.operation
                (request_id,generation,base_revision,result_revision,payload,payload_hash,receipt)
                VALUES (%s,%s,%s,%s,%s,%s,%s)""",
                (c.request_id,c.generation,c.revision,revision,payload,digest(payload),Jsonb(receipt)))
            self._record_principal(conn,c.request_id)
            apply()
            conn.execute("UPDATE tycoon.campaign SET revision=%s,verification_required=%s,tick=%s WHERE singleton",
                         (revision,c.request_id,tick))

    def _runtime_package(self,conn):
        from .progression import runtime_package
        from .world import runtime_actors
        return runtime_actors(conn,runtime_package(conn,self._package))

    def _commit_fact(self, request):
        def plan(conn,s):
            def apply():
                conn.execute("INSERT INTO tycoon.narrative_fact VALUES (%s,%s,%s,%s)",
                    (request.context.request_id,s["tick"],request.fact,request.visibility))
            return s["tick"],True,{"fact_id":str(request.context.request_id),"fact":request.fact,
                                   "visibility":request.visibility},apply
        self._commit(request,plan)

    def record_fact(self, request):
        self._commit_fact(request)
        return self.verify(request.context.request_id)

    def _commit_time(self, request):
        from .time_store import AdvanceTime, ResumeTime, plan
        if not isinstance(request,(AdvanceTime,ResumeTime)):
            raise StateError("unsupported time request")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)),
                     resume_pending=isinstance(request,ResumeTime))

    def advance_time(self, request):
        self._commit_time(request)
        return self.verify(request.context.request_id)

    def time_view(self):
        from .time_store import view
        self._package.require("time")
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return {"campaign_id":str(self._campaign),"generation":s["generation"],
                    "revision":s["revision"],**view(conn,s)}

    def _commit_payment(self, request):
        from .economy import Payment, Refund, plan
        if not isinstance(request,(Payment,Refund)):
            raise StateError("unsupported settlement")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))

    def settle_payment(self,request):
        self._commit_payment(request)
        return self.verify(request.context.request_id)

    def resolve_spending(self,request):
        from .host_spending import ResolvePendingSpending,plan_resolution
        if not isinstance(request,ResolvePendingSpending):
            raise StateError("unsupported spending resolution")
        self._commit(request,lambda conn,s:plan_resolution(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_obligation(self,request):
        from .obligations import RegisterObligation,plan_register
        if not isinstance(request,RegisterObligation):
            raise StateError("unsupported obligation registration")
        self._commit(request,lambda conn,s:plan_register(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def settle_obligation(self,request):
        from .obligations import SettleObligation,plan_settle
        if not isinstance(request,SettleObligation):
            raise StateError("unsupported obligation settlement")
        self._commit(request,lambda conn,s:plan_settle(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def end_obligation(self,request):
        from .obligations import EndObligation,plan_end
        if not isinstance(request,EndObligation):
            raise StateError("unsupported obligation termination")
        self._commit(request,lambda conn,s:plan_end(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def exchange(self,request):
        from .exchange import Exchange,plan
        if not isinstance(request,Exchange):
            raise StateError("unsupported exchange")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def purchase_and_advance(self,request):
        from .composite import PurchaseAndAdvance,plan
        if not isinstance(request,PurchaseAndAdvance):
            raise StateError("unsupported composite objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def obligation_view(self,subject,limit=10,offset=0):
        from .obligations import view
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return view(conn,subject,limit,offset)

    def holdings(self,owner_id):
        from .economy import holdings
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return {"campaign_id":str(self._campaign),"generation":s["generation"],
                    "revision":s["revision"],**holdings(conn,self._runtime_package(conn),owner_id)}

    def wealth(self,owner_id):
        from .wealth import wealth
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return {"campaign_id":str(self._campaign),"generation":s["generation"],
                    "revision":s["revision"],**wealth(conn,self._runtime_package(conn),owner_id)}

    def change_enterprise(self,request):
        from .enterprise_changes import EquityPurchase, RateChange, plan
        if not isinstance(request,(EquityPurchase,RateChange)):
            raise StateError("unsupported enterprise change")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_definition(self,request):
        from .progression import RegisterDefinition,plan_definition
        if not isinstance(request,RegisterDefinition):
            raise StateError("unsupported definition registration")
        self._commit(request,lambda conn,s:plan_definition(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_character(self,request):
        from .progression import RegisterCharacter,plan_character
        if not isinstance(request,RegisterCharacter):
            raise StateError("unsupported character registration")
        self._commit(request,lambda conn,s:plan_character(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def apply_progression(self,request):
        from .progression import ApplyEffect,plan
        if not isinstance(request,ApplyEffect):
            raise StateError("unsupported progression objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def character_view(self,actor_id):
        from .progression import view
        from .breakthrough import view as breakthroughs
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return {"campaign_id":str(self._campaign),"generation":s["generation"],
                    "revision":s["revision"],"tick":s["tick"],**view(conn,s,self._runtime_package(conn),actor_id),
                    "breakthroughs":breakthroughs(conn,s,self._runtime_package(conn),actor_id)}

    def breakthrough(self,request):
        from .breakthrough import ReserveBreakthrough, ResolveBreakthrough, plan
        if not isinstance(request,(ReserveBreakthrough,ResolveBreakthrough)):
            raise StateError("unsupported breakthrough objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def activate_reward(self,request):
        from .rewards import ActivateReward,plan_activation
        if not isinstance(request,ActivateReward):
            raise StateError("unsupported reward activation")
        self._commit(request,lambda conn,s:plan_activation(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def specify_reward(self,request):
        from .rewards import SpecifyReward,plan_specification
        if not isinstance(request,SpecifyReward):
            raise StateError("unsupported reward specification")
        self._commit(request,lambda conn,s:plan_specification(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def awaken_host(self,request):
        from .host import AwakenHost,plan
        if not isinstance(request,AwakenHost):
            raise StateError("unsupported host objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def discover_host_site(self,request):
        from .host_sites import DiscoverSite,plan_discover
        if not isinstance(request,DiscoverSite):
            raise StateError("unsupported site discovery")
        self._commit(request,lambda conn,s:plan_discover(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def claim_host_site(self,request):
        from .host_sites import ClaimSite,plan_claim
        if not isinstance(request,ClaimSite):
            raise StateError("unsupported site claim")
        self._commit(request,lambda conn,s:plan_claim(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def daily_sign_in(self,request):
        from .host_choices import DailySignIn,plan_sign_in
        if not isinstance(request,DailySignIn):
            raise StateError("unsupported sign-in objective")
        self._commit(request,lambda conn,s:plan_sign_in(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_host_resource(self,request):
        from .host_resources import RegisterResource,plan_register
        if not isinstance(request,RegisterResource):
            raise StateError("unsupported resource registration")
        self._commit(request,lambda conn,s:plan_register(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def buy_host_resource(self,request):
        from .host_resources import BuyResource,plan_buy
        if not isinstance(request,BuyResource):
            raise StateError("unsupported resource purchase")
        self._commit(request,lambda conn,s:plan_buy(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def use_host_resource(self,request):
        from .host_resources import UseResource,plan_use
        if not isinstance(request,UseResource):
            raise StateError("unsupported resource use")
        self._commit(request,lambda conn,s:plan_use(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def host_resource_catalog(self,actor_id,limit=10,offset=0):
        from .host_resources import catalog
        from .host import require_active
        if type(limit) is not int or not 1<=limit<=30 or type(offset) is not int or offset<0:
            raise StateError("invalid resource inspection bounds")
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            require_active(conn,self._runtime_package(conn),actor_id)
            return {"revision":s["revision"],**catalog(conn,actor_id,limit,offset)}

    def host_store_purchase(self,request):
        from .host_choices import StorePurchase,plan_store
        if not isinstance(request,StorePurchase):
            raise StateError("unsupported store objective")
        self._commit(request,lambda conn,s:plan_store(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_host_offer(self,request):
        from .host_offers import RegisterOffer,plan_register
        if not isinstance(request,RegisterOffer):
            raise StateError("unsupported offer registration")
        self._commit(request,lambda conn,s:plan_register(conn,s,request,self._runtime_package(conn)),resume_pending=True)
        return self.verify(request.context.request_id)

    def decide_host_offer(self,request):
        from .host_offers import DecideOffer,plan_decide
        if not isinstance(request,DecideOffer):
            raise StateError("unsupported offer decision")
        self._commit(request,lambda conn,s:plan_decide(conn,s,request,self._runtime_package(conn)),resume_pending=True)
        return self.verify(request.context.request_id)

    def host_offers(self,actor_id,limit=10,offset=0,*,pending=False):
        from .host_offers import candidates,offers
        from .host import config,require_active
        if type(limit) is not int or not 1<=limit<=30 or type(offset) is not int or offset<0:
            raise StateError("invalid offer inspection bounds")
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None or config(self._runtime_package(conn)) is None:
                raise StateError("host offers unavailable")
            require_active(conn,self._runtime_package(conn),actor_id)
            return {"revision":s["revision"],**(candidates if pending else offers)(conn,actor_id,limit,offset)}

    def move_host_custody(self,request):
        from .host_custody import MoveCustody,plan
        if not isinstance(request,MoveCustody):
            raise StateError("unsupported custody objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def complete_host_award(self,request):
        from .host_specification import CompleteHostAward,plan_completion
        if not isinstance(request,CompleteHostAward):
            raise StateError("unsupported award completion")
        self._commit(request,lambda conn,s:plan_completion(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def specify_host_award(self,request):
        from .host_specification import SpecifyHostAward,plan
        if not isinstance(request,SpecifyHostAward):
            raise StateError("unsupported award specification")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def host_status(self,actor_id,limit=10,offset=0):
        from .host_utility import status
        if type(limit) is not int or not 1<=limit<=30 or type(offset) is not int or offset<0:
            raise StateError("invalid status inspection bounds")
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return status(conn,s,self._runtime_package(conn),actor_id,limit,offset)

    def host_appraise_owned(self,asset_id):
        from .host_utility import owned_asset
        from .host import config
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            c=config(self._runtime_package(conn))
            if c is None:
                raise StateError("host appraisal unavailable")
            return owned_asset(conn,s,self._runtime_package(conn),c["actor_id"],asset_id)

    def host_inventory(self,actor_id,limit=10,offset=0):
        from .host_specification import inventory
        from .host import require_active
        if type(limit) is not int or not 1<=limit<=30 or type(offset) is not int or offset<0:
            raise StateError("invalid inventory inspection bounds")
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            require_active(conn,self._runtime_package(conn),actor_id)
            return {"revision":s["revision"],**inventory(conn,actor_id,limit,offset)}

    def claim_credit(self,request):
        from .host_draw import ClaimCredit,plan
        if not isinstance(request,ClaimCredit):
            raise StateError("unsupported host draw objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def host_pending_awards(self,actor_id,limit=10):
        from .host_draw import pending
        from .host import require_active
        if type(limit) is not int or not 1<=limit<=30:
            raise StateError("invalid pending award limit")
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            require_active(conn,self._runtime_package(conn),actor_id)
            return {"revision":s["revision"],**pending(conn,actor_id,limit)}

    def host_view(self,actor_id):
        from .host import view
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return {"revision":s["revision"],**view(conn,self._runtime_package(conn),actor_id)}

    def reward_view(self,actor_id,limit=20):
        from .rewards import view
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            from .host import require_active
            require_active(conn,self._runtime_package(conn),actor_id)
            return {"campaign_id":str(self._campaign),"generation":s["generation"],
                    "revision":s["revision"],**view(conn,self._runtime_package(conn),actor_id,limit)}

    def mission(self,request):
        from .milestones import MissionDecision,plan_decision
        if not isinstance(request,MissionDecision):
            raise StateError("unsupported mission objective")
        self._commit(request,lambda conn,s:plan_decision(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def milestone_view(self,actor_id):
        from .milestones import view
        from .evolution import view as evolution_view
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            from .host import require_active
            require_active(conn,self._runtime_package(conn),actor_id)
            return {"revision":s["revision"],"milestones":view(conn,self._runtime_package(conn),actor_id),
                    "evolution":evolution_view(conn,self._runtime_package(conn),actor_id)}

    def manifest_directive(self,request):
        from .world import ManifestDirective,plan_manifestation
        if not isinstance(request,ManifestDirective):
            raise StateError("unsupported world objective")
        self._commit(request,lambda conn,s:plan_manifestation(conn,s,request,self._runtime_package(conn)),resume_pending=True)
        return self.verify(request.context.request_id)

    def world_view(self,visibility="gm",limit=20):
        from .world import view
        with self._connect() as conn:
            self._readonly(conn)
            s=self._binding(conn)
            if s["verification_required"] is not None:
                raise StateError("verification required")
            return {"revision":s["revision"],"tick":s["tick"],**view(conn,self._runtime_package(conn),visibility,limit)}

    def retire_world_record(self,request):
        from .world import RetireWorldRecord,plan_retirement
        if not isinstance(request,RetireWorldRecord):
            raise StateError("unsupported world retirement")
        self._commit(request,lambda conn,s:plan_retirement(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_world_tension(self,request):
        from .world import RegisterWorldTension,plan_tension
        if not isinstance(request,RegisterWorldTension):
            raise StateError("unsupported world tension registration")
        self._commit(request,lambda conn,s:plan_tension(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_world_agenda(self,request):
        from .world import RegisterWorldAgenda,plan_agenda
        if not isinstance(request,RegisterWorldAgenda):
            raise StateError("unsupported world agenda registration")
        self._commit(request,lambda conn,s:plan_agenda(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_world_actor(self,request):
        from .world import RegisterWorldActor,plan_actor
        if not isinstance(request,RegisterWorldActor):
            raise StateError("unsupported world actor registration")
        self._commit(request,lambda conn,s:plan_actor(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def world_development(self,request):
        from .world_development import WorldDevelopment,plan
        if not isinstance(request,WorldDevelopment):
            raise StateError("unsupported world development")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def update_scene(self,request):
        from .scene import SetScene,RecordThread,plan
        if not isinstance(request,(SetScene,RecordThread)):
            raise StateError("unsupported scene objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def scene_context(self,visibility="gm",limit=10):
        from .scene import build
        with self._connect() as conn:
            self._readonly(conn)
            return build(conn,self._binding(conn),self._runtime_package(conn),visibility,limit)

    def operation_context(self,request_id,limit=10):
        from .scene import operation_context
        if type(limit) is not int or not 1<=limit<=30:
            raise StateError("invalid context limit")
        with self._connect() as conn:
            self._readonly(conn)
            binding=self._binding(conn)
            op=conn.execute("SELECT * FROM tycoon.operation WHERE request_id=%s",(request_id,)).fetchone()
            if op is not None:
                self._authorize_verification(conn,op,json.loads(op["payload"]))
            return operation_context(conn,binding,self._runtime_package(conn),request_id,limit,operation=op)

    def scene_detail(self,kind,identity,visibility="gm",offset=0,limit=10):
        from .scene import detail
        with self._connect() as conn:
            self._readonly(conn)
            return detail(conn,self._binding(conn),self._runtime_package(conn),kind,identity,visibility,offset,limit)

    def schedule(self,request):
        from .scheduling import ScheduleActivity,ScheduleAppointment,plan
        if not isinstance(request,(ScheduleActivity,ScheduleAppointment)):
            raise StateError("unsupported schedule objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def register_economic_entity(self,request):
        from .economy import RegisterEconomicEntity,plan_entity
        if not isinstance(request,RegisterEconomicEntity):
            raise StateError("unsupported economic registration")
        self._commit(request,lambda conn,s:plan_entity(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def form_enterprise(self,request):
        from .formation import FormEnterprise,plan
        if not isinstance(request,FormEnterprise):
            raise StateError("unsupported formation objective")
        self._commit(request,lambda conn,s:plan(conn,s,request,self._runtime_package(conn)))
        return self.verify(request.context.request_id)

    def verify(self, request_id):
        if not isinstance(request_id, UUID):
            raise StateError("invalid request identity")
        with self._connect() as conn:
            self._readonly(conn)
            s = self._binding(conn)
            op = conn.execute("SELECT * FROM tycoon.operation WHERE request_id=%s",(request_id,)).fetchone()
            if op is None:
                raise StateError("unknown operation")
            if op["generation"] != s["generation"]:
                raise StateError("operation belongs to previous generation")
            data=json.loads(op["payload"])
            self._authorize_verification(conn,op,data)
            if op["verified"]:
                return self._result(op["receipt"],s["revision"])
            generation,revision=s["generation"],s["revision"]
            receipt=op["receipt"]
            if (s["verification_required"] != request_id or revision != op["result_revision"]
                or op["payload_hash"] != digest(op["payload"])
                or data["campaign_id"] != str(self._campaign) or data["generation"] != generation
                or data["expected_revision"] != op["base_revision"] or data["request_id"] != str(request_id)
                or receipt["campaign_id"] != str(self._campaign) or receipt["generation"] != generation
                or receipt["revision"] != revision or receipt["tick"] != s["tick"]
                or receipt["request_id"] != str(request_id)):
                raise StateError("independent verification failed")
            if data["kind"]=="record_fact":
                fact=conn.execute("SELECT * FROM tycoon.narrative_fact WHERE fact_id=%s",(request_id,)).fetchone()
                if (fact is None or fact["fact"]!=data["fact"] or fact["visibility"]!=data["visibility"]
                    or fact["tick"]!=s["tick"] or receipt!=self._receipt(self._campaign,generation,
                       revision,s["tick"],request_id,fact["fact"],fact["visibility"])):
                    raise StateError("independent verification failed")
            elif data["kind"] in ("advance_time","resume_time"):
                from .time_store import verify_time
                verify_time(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="purchase_and_advance":
                from .composite import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"] in ("payment","refund"):
                from .economy import verify_economy
                verify_economy(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="resolve_spending":
                from .host_spending import verify_resolution
                verify_resolution(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_obligation":
                from .obligations import verify_register
                verify_register(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="end_obligation":
                from .obligations import verify_end
                verify_end(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="settle_obligation":
                from .obligations import verify_settle
                verify_settle(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="exchange":
                from .exchange import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_economic_entity":
                from .economy import verify_entity
                verify_entity(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="form_enterprise":
                from .formation import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"] in ("equity_purchase","rate_change"):
                from .enterprise_changes import verify_change
                verify_change(conn,s,op,data)
            elif data["kind"]=="register_definition":
                from .progression import verify_definition
                verify_definition(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_character":
                from .progression import verify_character
                verify_character(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="progression_effect":
                from .progression import verify_effect
                verify_effect(conn,s,op,data,self._runtime_package(conn))
                from .rewards import verify_selection
                verify_selection(conn,s,op,data,self._runtime_package(conn))
                from .milestones import verify_sources
                verify_sources(conn,s,op,self._runtime_package(conn),[{"source_id":data["source_id"],
                    "actor_id":data["actor_id"],"effect_id":data["effect_id"],"tick":s["tick"]}])
            elif data["kind"]=="awaken_host":
                from .host import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="discover_host_site":
                from .host_sites import verify_discover
                verify_discover(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="claim_host_site":
                from .host_sites import verify_claim
                verify_claim(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="daily_sign_in":
                from .host_choices import verify_sign_in
                verify_sign_in(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_host_resource":
                from .host_resources import verify_register
                verify_register(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="buy_host_resource":
                from .host_resources import verify_buy
                verify_buy(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="use_host_resource":
                from .host_resources import verify_use
                verify_use(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="host_store_purchase":
                from .host_choices import verify_store
                verify_store(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_host_offer":
                from .host_offers import verify_register
                verify_register(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="decide_host_offer":
                from .host_offers import verify_decide
                verify_decide(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="move_host_custody":
                from .host_custody import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="complete_host_award":
                from .host_specification import verify_completion
                verify_completion(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="specify_host_award":
                from .host_specification import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="claim_credit":
                from .host_draw import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="mission_decision":
                from .milestones import verify_decision
                verify_decision(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="activate_reward":
                from .rewards import verify_activation
                verify_activation(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="specify_reward":
                from .rewards import verify_specification
                verify_specification(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"] in ("reserve_breakthrough","resolve_breakthrough"):
                from .breakthrough import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="manifest_directive":
                from .world import verify_manifestation
                verify_manifestation(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="retire_world_record":
                from .world import verify_retirement
                verify_retirement(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_world_tension":
                from .world import verify_tension
                verify_tension(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_world_agenda":
                from .world import verify_agenda
                verify_agenda(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="register_world_actor":
                from .world import verify_actor
                verify_actor(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"]=="world_development":
                from .world_development import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"] in ("set_scene","record_thread"):
                from .scene import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            elif data["kind"] in ("schedule_activity","schedule_appointment"):
                from .scheduling import verify
                verify(conn,s,op,data,self._runtime_package(conn))
            else:
                raise StateError("unknown operation kind")
        with self._connect() as conn:
            s = self._binding(conn,lock=True)
            self._authorize_verification(conn,op,data)
            if s["generation"] == generation and s["revision"] == revision and s["verification_required"] == request_id:
                if conn.execute("UPDATE tycoon.operation SET verified=true WHERE request_id=%s AND NOT verified",(request_id,)).rowcount != 1:
                    raise StateError("verification acknowledgment conflict")
                conn.execute("UPDATE tycoon.campaign SET verification_required=NULL WHERE singleton")
                return self._result(receipt,revision)
            op = conn.execute("SELECT verified,receipt,generation FROM tycoon.operation WHERE request_id=%s",(request_id,)).fetchone()
            if op and op["verified"] and op["receipt"] == receipt and s["generation"] == generation == op["generation"]:
                return self._result(receipt,s["revision"])
            raise StateError("verification acknowledgment conflict")

    @staticmethod
    def _result(receipt, revision):
        return {"status":"verified" if receipt["revision"] == revision else "historical",
                "receipt":receipt,"current_revision":revision}
