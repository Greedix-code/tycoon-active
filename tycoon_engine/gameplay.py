"""Internal GM objective service, not an authenticated transport.

A context reference binds the intended revision and request identity before
dispatch. It is not proof of authority. Only typed fictional objectives are
exposed here; administration and arbitrary effect batches are not.
"""
from fractions import Fraction
import json
from uuid import UUID,uuid4

import psycopg

from .persistence import Context,RecordFact,StateError,AuthorityError,digest
from .modules import PackageError
from .economy import Payment,Refund,currencies
from .time_store import AdvanceTime,ResumeTime
from .scene import SetScene,RecordThread


def identity(value):
    if not isinstance(value,str):
        raise StateError("invalid reference")
    try:
        return UUID(value)
    except ValueError as exc:
        raise StateError("invalid reference") from exc


def amount_minor(package,currency,amount):
    definitions=currencies(package)
    if currency not in definitions or not isinstance(amount,str) or len(amount)>100:
        raise StateError("invalid monetary terms")
    # Major-unit decimal text only: no binary floats, exponents or implicit rounding.
    parts=amount.split(".")
    if len(parts)>2 or any(not p or not p.isascii() or not p.isdigit() for p in parts):
        raise StateError("invalid monetary terms")
    value=Fraction(amount)*10**definitions[currency]
    if value<=0 or value.denominator!=1:
        raise StateError("amount exceeds currency precision or is nonpositive")
    return value.numerator


def reference(package,scene):
    return {"campaign_id":scene["campaign_id"],"module_digest":package.digest,
            "generation":scene["generation"],"revision":scene["revision"],"request_id":str(uuid4())}


class Gameplay:
    """Trusted internal GM service; authorization and MCP binding follow separately."""
    def __init__(self,store):
        self.store=store
        self.package=store._package

    def _context(self,ref):
        if not isinstance(ref,dict) or set(ref)!={"campaign_id","module_digest","generation","revision","request_id"}:
            raise StateError("invalid context reference")
        if (identity(ref["campaign_id"])!=self.store._campaign or ref["module_digest"]!=self.package.digest
            or type(ref["generation"]) is not int or ref["generation"]<1
            or type(ref["revision"]) is not int or ref["revision"]<0):
            raise StateError("context binding mismatch")
        return Context(self.store._campaign,ref["generation"],ref["revision"],identity(ref["request_id"]))

    def _envelope(self,result):
        scene=result["scene"]
        result["next_context"]=reference(self.package,scene)
        pending=scene.get("pending")
        if pending:
            result["required_decision"]={"id":pending["id"],"kind":pending["kind"],
                "choices":["start"] if pending["kind"]=="appointment" else
                          ["manifest","continue"] if pending["kind"]=="world" else
                          (["register_host_offer"] if scene.get("host_offer_candidates",{}).get("candidates") else ["continue"])
                          if pending["kind"]=="host_offer" else ["continue"]}
            if result["status"]=="verified":
                result["status"]="blocked"
        return result

    def load(self):
        try:
            scene=self.store.scene_context()
            return self._envelope({"status":"verified","scene":scene})
        except (StateError,PackageError,psycopg.Error):
            return {"status":"unavailable","next_action":"Inspect operation status or reconcile campaign binding."}

    def status(self,request_id):
        """Read-only reconciliation. Never acknowledges or retries an operation."""
        try:
            rid=identity(request_id)
            with self.store._connect() as conn:
                self.store._readonly(conn)
                s=self.store._binding(conn)
                op=conn.execute("SELECT request_id,generation,result_revision,verified,payload FROM tycoon.operation WHERE request_id=%s",(rid,)).fetchone()
                if not op:
                    return {"status":"not_found","request_id":request_id}
                self.store._authorize_verification(conn,op,json.loads(op["payload"]))
                if op["generation"]!=s["generation"]:
                    return {"status":"previous_generation","request_id":request_id}
                status=("unverified" if not op["verified"] else
                    "verified" if op["result_revision"]==s["revision"] else "historical")
                return {"status":status,"request_id":request_id,"result_revision":op["result_revision"],
                        "current_revision":s["revision"]}
        except AuthorityError:
            return {"status":"denied","request_id":request_id}
        except (StateError,PackageError,psycopg.Error):
            return {"status":"unknown","request_id":request_id}

    def _execute(self,ref,make,perform):
        request=None
        try:
            ctx=self._context(ref)
            request=make(ctx)
            request.payload()
        except psycopg.Error:
            return {"status":"unknown","next_action":"Inspect campaign availability before dispatch."}
        except (StateError,PackageError,TypeError,ValueError):
            return {"status":"rejected","reason":"invalid_objective_or_context",
                    "next_action":"Correct the explicit terms; do not invent authority."}
        rid=str(ctx.request_id)
        try:
            perform(request)
        except AuthorityError:
            observed=self.status(rid)
            return {"status":"rejected" if observed["status"]=="not_found" else "denied",
                    "request_id":rid,"reason":"authority_denied",
                    "next_action":"No outcome is authorized for this principal; reconcile using authorized access."}
        except (StateError,PackageError,psycopg.Error) as exc:
            # Distinguish a failed precondition from a committed but unverified
            # operation and a conflicting use of an existing request ID.
            observed=self.status(rid)
            if observed["status"]=="not_found" and isinstance(exc,(StateError,PackageError)):
                message=str(exc)
                reason=next((code for phrase,code in (
                    ("stale context","stale_context"),("insufficient funds","insufficient_funds"),
                    ("resolve pending","pending_decision"),("verification required","verification_required"),
                    ("binding mismatch","binding_mismatch"),("capability not enabled","disabled_capability"))
                    if phrase in message),"precondition_failed")
                return {"status":"rejected","request_id":rid,"reason":reason,
                        "next_action":"Inspect current context and correct the precondition.",
                        "current":self.load()}
            if observed["status"] in ("verified","historical","unverified"):
                try:
                    with self.store._connect() as conn:
                        self.store._readonly(conn)
                        self.store._binding(conn)
                        self.store._authorize_replay(conn,ctx.request_id)
                        row=conn.execute("SELECT payload_hash,payload FROM tycoon.operation WHERE request_id=%s",(ctx.request_id,)).fetchone()
                        if not row or row["payload"]!=request.payload() or row["payload_hash"]!=digest(request.payload()):
                            return {"status":"rejected","request_id":rid,"reason":"request_identity_conflict",
                                    "next_action":"Inspect the original operation; never reuse its identity."}
                except (StateError,psycopg.Error):
                    return {"status":"unknown","request_id":rid,"next_action":"Inspect original operation status."}
            return {**observed,"next_action":"Inspect the original request; reconcile before further actions."}
        try:
            return self._envelope(self.store.operation_context(ctx.request_id))
        except (StateError,PackageError,psycopg.Error):
            return {**self.status(rid),"context_available":False,
                    "next_action":"Inspect the original verified operation and refresh context."}

    def advance(self,ref,target,authority_ref):
        return self._execute(ref,lambda c:AdvanceTime(c,target,authority_ref),self.store.advance_time)

    def continue_time(self,ref,pending_id,decision,authority_ref):
        return self._execute(ref,lambda c:ResumeTime(c,pending_id,decision,authority_ref),self.store.advance_time)

    def purchase(self,ref,payer,recipient,currency,amount,purpose,authority_ref,asset_id=None,eligibility_ref=None):
        return self._execute(ref,lambda c:Payment(c,"purchase",payer,recipient,currency,
            amount_minor(self.package,currency,amount),purpose,authority_ref,asset_id,eligibility_ref),self.store.settle_payment)

    def purchase_and_advance(self,ref,payer,recipient,currency,amount,purpose,target,authority_ref,asset_id=None,eligibility_ref=None):
        from .composite import PurchaseAndAdvance
        return self._execute(ref,lambda c:PurchaseAndAdvance(c,payer,recipient,currency,
            amount_minor(self.package,currency,amount),purpose,authority_ref,target,asset_id,eligibility_ref),
            self.store.purchase_and_advance)

    def resolve_spending(self,ref,purchase_id,classification,evidence_ref,authority_ref):
        from .host_spending import ResolvePendingSpending
        return self._execute(ref,lambda c:ResolvePendingSpending(c,identity(purchase_id),classification,
            evidence_ref,authority_ref),self.store.resolve_spending)

    def register_obligation(self,ref,obligation_id,payer,recipient,currency,amount,interval_ticks,terms,authority_ref):
        from .obligations import RegisterObligation
        return self._execute(ref,lambda c:RegisterObligation(c,obligation_id,payer,recipient,currency,
            amount_minor(self.package,currency,amount),interval_ticks,terms,authority_ref),self.store.register_obligation)

    def settle_obligation(self,ref,obligation_id,authority_ref):
        from .obligations import SettleObligation
        return self._execute(ref,lambda c:SettleObligation(c,obligation_id,authority_ref),
                             self.store.settle_obligation)

    def end_obligation(self,ref,obligation_id,reason,authority_ref):
        from .obligations import EndObligation
        return self._execute(ref,lambda c:EndObligation(c,obligation_id,reason,authority_ref),self.store.end_obligation)

    def register_economic_entity(self,ref,entity_type,entity_id,owner_id,name,category,authority_ref,currency=None,control_id=None):
        from .economy import RegisterEconomicEntity
        return self._execute(ref,lambda c:RegisterEconomicEntity(c,entity_type,entity_id,owner_id,name,category,
                             authority_ref,currency,control_id),self.store.register_economic_entity)

    def transfer(self,ref,payer,recipient,currency,amount,purpose,authority_ref):
        return self._execute(ref,lambda c:Payment(c,"transfer",payer,recipient,currency,
            amount_minor(self.package,currency,amount),purpose,authority_ref),self.store.settle_payment)

    def exchange(self,ref,customer_from,dealer_from,dealer_to,customer_to,
                 from_currency,to_currency,amount,rate,fee,minimum_received,quote_ref,expires_tick,authority_ref):
        from .exchange import Exchange
        def nonnegative_major(currency,value):
            # Reuse the ordinary exact decimal parser; allow explicit zero for quote terms.
            if isinstance(value,str) and value and all(c in "0." for c in value):
                parts=value.split(".")
                if len(parts)<=2 and all(parts) and len(value)<=100:
                    precision=currencies(self.package).get(currency)
                    if precision is not None and (len(parts)==1 or len(parts[1])<=precision):
                        return 0
            return amount_minor(self.package,currency,value)
        return self._execute(ref,lambda c:Exchange(c,customer_from,dealer_from,dealer_to,customer_to,
            from_currency,to_currency,amount_minor(self.package,from_currency,amount),rate,
            nonnegative_major(to_currency,fee),nonnegative_major(to_currency,minimum_received),
            quote_ref,expires_tick,authority_ref),self.store.exchange)

    def refund(self,ref,original_id,currency,amount,authority_ref):
        # Resolve currency from the original settlement, not caller-supplied
        # currency alone. Reject discrepancies before applying any settlement.
        def make(c):
            original=identity(original_id)
            with self.store._connect() as conn:
                self.store._readonly(conn)
                self.store._binding(conn)
                row=conn.execute("SELECT currency FROM tycoon.settlement WHERE id=%s AND kind='purchase'",(original,)).fetchone()
            if not row or row["currency"]!=currency:
                raise StateError("invalid original currency")
            return Refund(c,original,amount_minor(self.package,currency,amount),authority_ref)
        return self._execute(ref,make,self.store.settle_payment)

    def awaken_host(self,ref,actor_id,cause_request,authority_ref):
        from .host import AwakenHost
        return self._execute(ref,lambda c:AwakenHost(c,actor_id,identity(cause_request),authority_ref),
                             self.store.awaken_host)

    def discover_host_site(self,ref,actor_id,site_id,name,location_id,significance,significance_basis,evidence_id,authority_ref):
        from .host_sites import DiscoverSite
        return self._execute(ref,lambda c:DiscoverSite(c,actor_id,site_id,name,location_id,
            significance,significance_basis,identity(evidence_id),authority_ref),self.store.discover_host_site)

    def claim_host_site(self,ref,actor_id,site_id,retain,authority_ref):
        from .host_sites import ClaimSite
        return self._execute(ref,lambda c:ClaimSite(c,actor_id,site_id,retain,authority_ref),self.store.claim_host_site)

    def daily_sign_in(self,ref,actor_id,retain,authority_ref):
        from .host_choices import DailySignIn
        return self._execute(ref,lambda c:DailySignIn(c,actor_id,retain,authority_ref),self.store.daily_sign_in)

    def host_store_purchase(self,ref,actor_id,item,quantity,authority_ref,attribute_id=None):
        from .host_choices import StorePurchase
        return self._execute(ref,lambda c:StorePurchase(c,actor_id,item,quantity,attribute_id,authority_ref),self.store.host_store_purchase)

    def register_host_offer(self,ref,actor_id,candidate_id,objective_key,objective,rank,predicate,authority_ref,deadline_tick=None):
        from .host_offers import RegisterOffer
        return self._execute(ref,lambda c:RegisterOffer(c,actor_id,identity(candidate_id),objective_key,objective,rank,predicate,deadline_tick,authority_ref),self.store.register_host_offer)

    def decide_host_offer(self,ref,actor_id,offer_id,decision,authority_ref):
        from .host_offers import DecideOffer
        return self._execute(ref,lambda c:DecideOffer(c,actor_id,identity(offer_id),decision,authority_ref),self.store.decide_host_offer)

    def register_host_resource(self,ref,actor_id,offer_id,name,rarity,unit,skill_id,points_per_unit,condition,requirements,unique_item,authority_ref):
        from .host_resources import RegisterResource
        return self._execute(ref,lambda c:RegisterResource(c,actor_id,offer_id,name,rarity,unit,skill_id,
            points_per_unit,condition,requirements,unique_item,authority_ref),self.store.register_host_resource)

    def buy_host_resource(self,ref,actor_id,offer_id,terms_digest,quantity,authority_ref):
        from .host_resources import BuyResource
        return self._execute(ref,lambda c:BuyResource(c,actor_id,offer_id,terms_digest,quantity,authority_ref),
                             self.store.buy_host_resource)

    def use_host_resource(self,ref,actor_id,asset_id,quantity,evidence_id,authority_ref,method_id=None):
        from .host_resources import UseResource
        return self._execute(ref,lambda c:UseResource(c,actor_id,asset_id,quantity,identity(evidence_id),authority_ref,method_id),
                             self.store.use_host_resource)

    def move_host_custody(self,ref,actor_id,asset_id,direction,evidence_id,authority_ref):
        from .host_custody import MoveCustody
        return self._execute(ref,lambda c:MoveCustody(c,actor_id,asset_id,direction,identity(evidence_id),authority_ref),
                             self.store.move_host_custody)

    def complete_host_award(self,ref,actor_id,credit_id,authority_ref,consent_ref=None):
        from .host_specification import CompleteHostAward
        return self._execute(ref,lambda c:CompleteHostAward(c,actor_id,identity(credit_id),authority_ref,consent_ref),
                             self.store.complete_host_award)

    def specify_host_award(self,ref,actor_id,credit_id,specification,authority_ref):
        from .host_specification import SpecifyHostAward
        effect=specification.get("effect",{})
        if effect.get("kind")=="physical_lot" and "conversion" in effect and effect["conversion"] is None:
            specification={**specification,"effect":{k:v for k,v in effect.items() if k!="conversion"}}
        return self._execute(ref,lambda c:SpecifyHostAward(c,actor_id,identity(credit_id),specification,authority_ref),
                             self.store.specify_host_award)

    def claim_credit(self,ref,actor_id,credit_class,authority_ref):
        from .host_draw import ClaimCredit
        return self._execute(ref,lambda c:ClaimCredit(c,actor_id,credit_class,authority_ref),
                             self.store.claim_credit)

    def record_fact(self,ref,fact,visibility,authority_ref):
        return self._execute(ref,lambda c:RecordFact(c,fact,visibility,authority_ref),self.store.record_fact)

    def set_scene(self,ref,location,participants,objective,authority_ref):
        return self._execute(ref,lambda c:SetScene(c,location,tuple(participants),objective,authority_ref),self.store.update_scene)

    def manifest(self,ref,directive_id,fact,authority_ref):
        from .world import ManifestDirective
        return self._execute(ref,lambda c:ManifestDirective(c,identity(directive_id),fact,authority_ref),self.store.manifest_directive)


    def inspect(self,topic,subject=None,limit=10,offset=0):
        """Read-only targeted inspection, never consumes an operation identity."""
        try:
            if type(limit) is not int or not 1<=limit<=30 or type(offset) is not int or offset<0:
                raise StateError("invalid inspection bounds")
            if topic in ("actor","thread","topic"):
                return {"status":"verified",**self.store.scene_detail(topic,subject,offset=offset,limit=limit)}
            if not isinstance(subject,str) or not subject.strip():
                raise StateError("inspection subject required")
            readers={"holdings":self.store.holdings,"wealth":self.store.wealth,
                     "character":self.store.character_view,"milestones":self.store.milestone_view,
                     "host":self.store.host_view}
            if topic=="rewards":
                result=self.store.reward_view(subject,limit)
            elif topic=="pending_awards":
                result=self.store.host_pending_awards(subject,limit)
            elif topic=="host_inventory":
                result=self.store.host_inventory(subject,limit,offset)
            elif topic=="host_resource_catalog":
                result=self.store.host_resource_catalog(subject,limit,offset)
            elif topic=="host_offer_candidates":
                result=self.store.host_offers(subject,limit,offset,pending=True)
            elif topic=="host_offers":
                result=self.store.host_offers(subject,limit,offset)
            elif topic=="obligations":
                result=self.store.obligation_view(subject,limit,offset)
            elif topic=="host_status":
                result=self.store.host_status(subject,limit,offset)
            elif topic=="host_appraisal":
                result=self.store.host_appraise_owned(subject)
            elif topic in readers:
                result=readers[topic](subject)
            else:
                raise StateError("unsupported inspection")
            return {"status":"verified","detail":result}
        except (StateError,PackageError,TypeError,ValueError):
            return {"status":"rejected","reason":"inspection_not_available"}
        except psycopg.Error:
            return {"status":"unknown","next_action":"Refresh campaign availability."}

    def acquire_equity(self,ref,enterprise_id,buyer,seller,share,amount,authority_ref):
        from .enterprise_changes import EquityPurchase
        def make(c):
            with self.store._connect() as conn:
                self.store._readonly(conn)
                self.store._binding(conn)
                row=conn.execute("""SELECT a.currency FROM tycoon.enterprise e
                    JOIN tycoon.account a ON a.id=e.cash_account WHERE e.id=%s""",(enterprise_id,)).fetchone()
            if not row:
                raise StateError("unknown enterprise")
            return EquityPurchase(c,enterprise_id,buyer,seller,share,
                                  amount_minor(self.package,row["currency"],amount),authority_ref)
        return self._execute(ref,make,self.store.change_enterprise)

    def change_strategy(self,ref,enterprise_id,revenue_minor_per_tick,cost_minor_per_tick,distribution,authority_ref):
        from .enterprise_changes import RateChange
        return self._execute(ref,lambda c:RateChange(c,enterprise_id,revenue_minor_per_tick,
            cost_minor_per_tick,distribution,authority_ref),self.store.change_enterprise)

    def register_definition(self,ref,definition_id,definition_kind,name,description,ranks,authority_ref,changes=None,continuous=None,realm=None,foundation=None):
        from .progression import RegisterDefinition
        return self._execute(ref,lambda c:RegisterDefinition(c,definition_id,definition_kind,name,description,ranks,authority_ref,changes,continuous,realm,foundation),
                             self.store.register_definition)

    def register_character(self,ref,actor_id,name,values,authority_ref):
        from .progression import RegisterCharacter
        return self._execute(ref,lambda c:RegisterCharacter(c,actor_id,name,values,authority_ref),
                             self.store.register_character)

    def progression(self,ref,actor_id,effect_id,authority_ref):
        """Apply one configured direct effect, not an arbitrary stat edit."""
        from .progression import ApplyEffect
        return self._execute(ref,lambda c:ApplyEffect(c,actor_id,effect_id,c.request_id,authority_ref),
                             self.store.apply_progression)

    def breakthrough(self,ref,actor_id,rule_id,decision,authority_ref):
        from .breakthrough import ReserveBreakthrough,ResolveBreakthrough
        def make(c):
            if decision=="offer":
                return ReserveBreakthrough(c,actor_id,rule_id,authority_ref)
            return ResolveBreakthrough(c,actor_id,rule_id,decision,authority_ref)
        return self._execute(ref,make,self.store.breakthrough)

    def mission(self,ref,actor_id,rule_id,decision,authority_ref):
        from .milestones import MissionDecision
        return self._execute(ref,lambda c:MissionDecision(c,actor_id,rule_id,decision,authority_ref),
                             self.store.mission)

    def activate_reward(self,ref,reward_id,authority_ref):
        from .rewards import ActivateReward
        return self._execute(ref,lambda c:ActivateReward(c,identity(reward_id),authority_ref),
                             self.store.activate_reward)

    def specify_reward(self,ref,reward_id,title,description,effect_id,authority_ref):
        from .rewards import SpecifyReward
        return self._execute(ref,lambda c:SpecifyReward(c,identity(reward_id),title,description,effect_id,authority_ref),
                             self.store.specify_reward)

    def retire_world_record(self,ref,record_type,world_id,reason,authority_ref):
        from .world import RetireWorldRecord
        return self._execute(ref,lambda c:RetireWorldRecord(c,record_type,world_id,reason,authority_ref),
                             self.store.retire_world_record)

    def register_world_tension(self,ref,tension_id,actor_id,target_id,profile,grievance,authority_ref,conflict_profile=None):
        from .world import RegisterWorldTension
        return self._execute(ref,lambda c:RegisterWorldTension(c,tension_id,actor_id,target_id,profile,grievance,authority_ref,conflict_profile),
                             self.store.register_world_tension)

    def register_world_agenda(self,ref,agenda_id,actor_id,profile,authority_ref,goal=None,increment=None,opportunity=None):
        from .world import RegisterWorldAgenda
        return self._execute(ref,lambda c:RegisterWorldAgenda(c,agenda_id,actor_id,profile,authority_ref,goal,increment,opportunity),
                             self.store.register_world_agenda)

    def register_world_actor(self,ref,actor_id,name,motive,authority_ref):
        from .world import RegisterWorldActor
        return self._execute(ref,lambda c:RegisterWorldActor(c,actor_id,name,motive,authority_ref),
                             self.store.register_world_actor)

    def develop_world(self,ref,tension_id,fact,visibility,authority_ref,fact_key=None,belief=None,grievance=None):
        from .world_development import WorldDevelopment
        return self._execute(ref,lambda c:WorldDevelopment(c,tension_id,fact,visibility,authority_ref,
            fact_key,belief,grievance),self.store.world_development)

    def record_thread(self,ref,thread_id,location,entities,summary,visibility,status,authority_ref):
        return self._execute(ref,lambda c:RecordThread(c,thread_id,location,tuple(entities),summary,
            visibility,status,authority_ref),self.store.update_scene)


    def schedule_activity(self,ref,template_id,actor_id,start,duration,authority_ref):
        from .scheduling import ScheduleActivity
        return self._execute(ref,lambda c:ScheduleActivity(c,template_id,actor_id,start,duration,authority_ref),
                             self.store.schedule)

    def schedule_appointment(self,ref,label,start,duration,required,authority_ref):
        from .scheduling import ScheduleAppointment
        return self._execute(ref,lambda c:ScheduleAppointment(c,label,start,duration,required,authority_ref),
                             self.store.schedule)


    def form_enterprise(self,ref,enterprise_id,founder_account,market_account,manager_id,
                        capital,revenue_minor_per_tick,cost_minor_per_tick,distribution,authority_ref):
        from .formation import FormEnterprise
        def make(c):
            with self.store._connect() as conn:
                self.store._readonly(conn)
                self.store._binding(conn)
                row=conn.execute("SELECT currency FROM tycoon.account WHERE id=%s",(founder_account,)).fetchone()
            if not row:
                raise StateError("unknown founder account")
            return FormEnterprise(c,enterprise_id,founder_account,market_account,manager_id,
                amount_minor(self.package,row["currency"],capital),revenue_minor_per_tick,
                cost_minor_per_tick,distribution,authority_ref)
        return self._execute(ref,make,self.store.form_enterprise)
