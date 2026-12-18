"""MCP gameplay contract for an already trusted, bound GM service.

This factory does not authenticate users or start a listener. It is for
isolated development and protocol tests until deployment authorization is
implemented. No administration, arbitrary SQL or real-world transactions.
"""
from typing import Annotated,Literal
from mcp.server import MCPServer
from mcp.types import ToolAnnotations
from pydantic import BaseModel,ConfigDict,Field
from .gameplay import Gameplay

Label=Annotated[str,Field(min_length=1,max_length=200)]
Narrative=Annotated[str,Field(min_length=1,max_length=4000)]
Numeric=Annotated[str,Field(min_length=1,max_length=100)]
Tick=Annotated[int,Field(ge=0,le=2**63-1)]
Positive=Annotated[int,Field(gt=0,le=2**63-1)]
Actors=Annotated[list[Label],Field(max_length=20)]
Limit=Annotated[int,Field(ge=1,le=30)]

class StrictModel(BaseModel):
    model_config=ConfigDict(strict=True,extra="forbid")

class Reference(StrictModel):
    campaign_id: Label
    module_digest: Annotated[str,Field(pattern=r"^[0-9a-f]{64}$")]
    generation: Positive
    revision: Tick
    request_id: Label

class Objective(StrictModel):
    authority_ref: Label

class Advance(Objective):
    kind: Literal["advance"]
    target: Tick

class Continue(Objective):
    kind: Literal["continue"]
    pending_id: Label
    decision: Literal['start','continue']

class ScheduleActivity(Objective):
    kind: Literal["schedule_activity"]
    template_id: Label
    actor_id: Label
    start: Tick
    duration: Positive

class ScheduleAppointment(Objective):
    kind: Literal["schedule_appointment"]
    label: Label
    start: Tick
    duration: Positive
    required: bool

TimeAction=Annotated[Advance | Continue | ScheduleActivity | ScheduleAppointment,Field(discriminator="kind")]

class Purchase(Objective):
    kind: Literal["purchase"]
    payer: Label
    recipient: Label
    currency: Label
    amount: Numeric
    purpose: Label
    asset_id: Label | None = None
    eligibility_ref: Label | None = None

class PurchaseAndAdvance(Objective):
    kind: Literal["purchase_and_advance"]
    payer: Label
    recipient: Label
    currency: Label
    amount: Numeric
    purpose: Label
    target: Tick
    asset_id: Label | None = None
    eligibility_ref: Label | None = None

class Transfer(Objective):
    kind: Literal["transfer"]
    payer: Label
    recipient: Label
    currency: Label
    amount: Numeric
    purpose: Label

class Refund(Objective):
    kind: Literal["refund"]
    original_id: Label
    currency: Label
    amount: Numeric

class CurrencyExchange(Objective):
    kind: Literal["exchange"]
    customer_from: Label
    dealer_from: Label
    dealer_to: Label
    customer_to: Label
    from_currency: Label
    to_currency: Label
    amount: Numeric
    rate: Numeric
    fee: Numeric
    minimum_received: Numeric
    quote_ref: Label
    expires_tick: Tick

class RegisterEconomicEntityAction(Objective):
    kind: Literal["register_economic_entity"]
    entity_type: Literal["account","asset"]
    entity_id: Label
    owner_id: Label
    name: Label
    category: Label
    currency: Label | None = None
    control_id: Label | None = None

class ResolveSpendingAction(Objective):
    kind: Literal["resolve_spending"]
    purchase_id: Label
    classification: Literal["eligible","excluded"]
    evidence_ref: Label

class RegisterObligationAction(Objective):
    kind: Literal["register_obligation"]
    obligation_id: Label
    payer: Label
    recipient: Label
    currency: Label
    amount: Numeric
    interval_ticks: Positive
    terms: Narrative

class EndObligationAction(Objective):
    kind: Literal["end_obligation"]
    obligation_id: Label
    reason: Narrative

class SettleObligationAction(Objective):
    kind: Literal["settle_obligation"]
    obligation_id: Label

CommerceAction=Annotated[Purchase | PurchaseAndAdvance | Transfer | Refund | CurrencyExchange | RegisterEconomicEntityAction | ResolveSpendingAction | RegisterObligationAction | EndObligationAction | SettleObligationAction,Field(discriminator="kind")]

class Formation(Objective):
    kind: Literal["form"]
    enterprise_id: Label
    founder_account: Label
    market_account: Label
    manager_id: Label
    capital: Numeric
    revenue_minor_per_tick: Numeric
    cost_minor_per_tick: Numeric
    distribution: Numeric

class Acquisition(Objective):
    kind: Literal["acquire_equity"]
    enterprise_id: Label
    buyer: Label
    seller: Label
    share: Numeric
    amount: Numeric

class Strategy(Objective):
    kind: Literal["change_strategy"]
    enterprise_id: Label
    revenue_minor_per_tick: Numeric
    cost_minor_per_tick: Numeric
    distribution: Numeric

EnterpriseAction=Annotated[Formation | Acquisition | Strategy,Field(discriminator="kind")]

class Progression(Objective):
    kind: Literal["progression"]
    actor_id: Label
    effect_id: Label

class Breakthrough(Objective):
    kind: Literal["breakthrough"]
    actor_id: Label
    rule_id: Label
    decision: Literal['offer','accept','decline']

class RuntimeRank(StrictModel):
    id: Label
    at: Numeric

class RegisterDefinitionAction(Objective):
    kind: Literal["register_definition"]
    definition_id: Label
    definition_kind: Literal["skill","knowledge","ability","method","resource","cultivation_method","cultivation_realm","foundation_transition"]
    name: Label
    description: Narrative
    ranks: list[RuntimeRank] = Field(default_factory=list,max_length=30)
    changes: list[dict] | None = None
    continuous: dict | None = None
    realm: dict | None = None
    foundation: dict | None = None

class RegisterCharacterAction(Objective):
    kind: Literal["register_character"]
    actor_id: Label
    name: Label
    values: dict[Label,Numeric] = Field(default_factory=dict,max_length=100)

CharacterAction=Annotated[Progression | Breakthrough | RegisterDefinitionAction | RegisterCharacterAction,Field(discriminator="kind")]

class Mission(Objective):
    kind: Literal["mission"]
    actor_id: Label
    rule_id: Label
    decision: Literal['offer','accept','decline']

class Activate(Objective):
    kind: Literal["activate_reward"]
    reward_id: Label

class Specify(Objective):
    kind: Literal["specify_reward"]
    reward_id: Label
    title: Label
    description: Narrative
    effect_id: Label

class HostAwakening(Objective):
    kind: Literal["awaken_host"]
    actor_id: Label
    cause_request: Label

class CreditClaim(Objective):
    kind: Literal["claim_credit"]
    actor_id: Label
    credit_class: Literal["standard","premium","supreme"]

class DiscoverHostSiteAction(Objective):
    kind: Literal["discover_host_site"]
    actor_id: Label
    site_id: Label
    name: Label
    location_id: Label
    significance: Literal["meaningful","epochal"]
    significance_basis: Narrative
    evidence_id: Label

class ClaimHostSiteAction(Objective):
    kind: Literal["claim_host_site"]
    actor_id: Label
    site_id: Label
    retain: bool = False

class DailySignInAction(Objective):
    kind: Literal["daily_sign_in"]
    actor_id: Label
    retain: bool = False

class RegisterHostResourceAction(Objective):
    kind: Literal["register_host_resource"]
    actor_id: Label
    offer_id: Label
    name: Label
    rarity: Label
    unit: Label
    skill_id: Label
    points_per_unit: Numeric
    condition: Narrative
    requirements: Narrative
    unique_item: bool

class BuyHostResourceAction(Objective):
    kind: Literal["buy_host_resource"]
    actor_id: Label
    offer_id: Label
    terms_digest: Label
    quantity: int

class UseHostResourceAction(Objective):
    kind: Literal["use_host_resource"]
    actor_id: Label
    asset_id: Label
    quantity: int
    evidence_id: Label
    method_id: Label | None = None

class StorePurchaseAction(Objective):
    kind: Literal["host_store_purchase"]
    actor_id: Label
    item: Literal["attribute","standard","premium","supreme"]
    quantity: int
    attribute_id: Label | None = None

class CurrencyAwardEffect(StrictModel):
    kind: Literal["currency"]
    currency: Label
    amount_minor: Numeric

class MasteryAwardEffect(StrictModel):
    kind: Literal["mastery_floor"]
    definition_id: Label
    points: Numeric

class DirectNumericChange(StrictModel):
    action: Literal["delta","floor"]
    definition: Label
    amount: Numeric

class DirectModifierChange(StrictModel):
    action: Literal["modifier"]
    definition: Label
    amount: Numeric
    slot: Label
    duration: Positive

class DirectGrantChange(StrictModel):
    action: Literal["grant"]
    definition: Label

class CharacterAwardEffect(StrictModel):
    kind: Literal["character_effect"]
    changes: list[Annotated[DirectNumericChange | DirectModifierChange | DirectGrantChange,Field(discriminator="action")]]

class CultivationConversionTerms(StrictModel):
    definition_id: Label
    units_per_item: Numeric

class PhysicalLotAwardEffect(StrictModel):
    kind: Literal["physical_lot"]
    condition: Narrative
    nonliving: Literal[True]
    conversion: CultivationConversionTerms | None = None

class MoveHostCustodyAction(Objective):
    kind: Literal["move_host_custody"]
    actor_id: Label
    asset_id: Label
    direction: Literal["deposit","retrieve"]
    evidence_id: Label

class AssetTitleAwardEffect(StrictModel):
    kind: Literal["asset_title"]
    asset_category: Label

class FactualEntitlementAwardEffect(StrictModel):
    kind: Literal["factual_entitlement"]
    entitlement_type: Literal["knowledge","service","access","capability"]
    terms: Narrative

class PendingAwardEffect(StrictModel):
    kind: Literal["pending_domain"]
    domain: Label
    definition: Narrative
    magnitude: Narrative
    requirements: Narrative

class AwardSpecification(StrictModel):
    name: Label
    category: Label
    rarity: Label
    quantity: Numeric
    unit: Label
    scope: Narrative
    intrinsic_significance: Narrative
    conditions: Narrative
    duration: Narrative
    ownership: Narrative
    compatibility: Narrative
    activation: Label
    access: Narrative
    effect: Annotated[CurrencyAwardEffect | MasteryAwardEffect | CharacterAwardEffect | PhysicalLotAwardEffect | AssetTitleAwardEffect | FactualEntitlementAwardEffect | PendingAwardEffect,Field(discriminator="kind")]

class CompleteHostAwardAction(Objective):
    kind: Literal["complete_host_award"]
    actor_id: Label
    credit_id: Label
    consent_ref: Narrative | None = None

class SpecifyHostAwardAction(Objective):
    kind: Literal["specify_host_award"]
    actor_id: Label
    credit_id: Label
    specification: AwardSpecification

class SkillRankPredicate(StrictModel):
    kind: Literal["skill_rank"]
    definition_id: Label
    rank_id: Label

class RegisterHostOfferAction(Objective):
    kind: Literal["register_host_offer"]
    actor_id: Label
    candidate_id: Label
    objective_key: Label
    objective: Narrative
    rank: Literal["minor","moderate","major","extraordinary","historic"]
    predicate: SkillRankPredicate
    deadline_tick: Tick | None = None

class DecideHostOfferAction(Objective):
    kind: Literal["decide_host_offer"]
    actor_id: Label
    offer_id: Label
    decision: Literal["accept","decline"]

SystemAction=Annotated[Mission | Activate | Specify | HostAwakening | CreditClaim | DiscoverHostSiteAction | ClaimHostSiteAction | DailySignInAction | StorePurchaseAction | RegisterHostResourceAction | BuyHostResourceAction | UseHostResourceAction | SpecifyHostAwardAction | CompleteHostAwardAction | MoveHostCustodyAction | RegisterHostOfferAction | DecideHostOfferAction,Field(discriminator="kind")]

class Develop(Objective):
    kind: Literal["develop"]
    tension_id: Label
    fact: Narrative
    visibility: Literal['gm','player']
    fact_key: Label | None = None
    belief: Narrative | None = None
    grievance: Tick | None = None

class Manifest(Objective):
    kind: Literal["manifest"]
    directive_id: Label
    fact: Narrative

class RegisterWorldActorAction(Objective):
    kind: Literal["register_world_actor"]
    actor_id: Label
    name: Label
    motive: Narrative

class RegisterWorldAgendaAction(Objective):
    kind: Literal["register_world_agenda"]
    agenda_id: Label
    actor_id: Label
    profile: Label
    goal: int | None = None
    increment: int | None = None
    opportunity: Narrative | None = None

class RegisterWorldTensionAction(Objective):
    kind: Literal["register_world_tension"]
    tension_id: Label
    actor_id: Label
    target_id: Label
    profile: Label
    grievance: int
    conflict_profile: dict | None = None

class RetireWorldRecordAction(Objective):
    kind: Literal["retire_world_record"]
    record_type: Literal["agenda","tension"]
    world_id: Label
    reason: Narrative

WorldAction=Annotated[Develop | Manifest | RegisterWorldActorAction | RegisterWorldAgendaAction | RegisterWorldTensionAction | RetireWorldRecordAction,Field(discriminator="kind")]

class Fact(Objective):
    kind: Literal["record_fact"]
    fact: Narrative
    visibility: Literal['gm','player']

class Scene(Objective):
    kind: Literal["set_scene"]
    location: Label
    participants: Actors
    objective: Narrative

class Thread(Objective):
    kind: Literal["record_thread"]
    thread_id: Label
    location: Label
    entities: Actors
    summary: Narrative
    visibility: Literal['gm','player']
    status: Literal['open','closed']

NarrativeAction=Annotated[Fact | Scene | Thread,Field(discriminator="kind")]

def build_test_server(game: Gameplay):
    """Create an in-process-only development adapter; no production entrypoint."""
    if not isinstance(game,Gameplay):
        raise TypeError("bound gameplay service required")
    server=MCPServer("Tycoon Engine — isolated development")
    read=ToolAnnotations(readOnlyHint=True,openWorldHint=False)
    write=ToolAnnotations(readOnlyHint=False,destructiveHint=True,idempotentHint=True,openWorldHint=False)

    @server.tool(annotations=read)
    def load() -> dict:
        """Load the current verified GM scene and next operation reference."""
        return game.load()

    @server.tool(annotations=read)
    def inspect(topic: Literal["actor","thread","topic","holdings","wealth","character","milestones","rewards","host","pending_awards","host_inventory","host_resource_catalog","host_status","host_appraisal","host_offer_candidates","host_offers","obligations"],
                subject: Label,limit: Limit=10,offset: Tick=0) -> dict:
        """Retrieve targeted GM campaign detail without changing state."""
        return game.inspect(topic,subject,limit,offset)

    @server.tool(annotations=read)
    def operation_status(request_id: Label) -> dict:
        """Check the original request identity without retrying or mutating it."""
        return game.status(request_id)

    def dispatch(ref,action,handlers):
        # Only exact, declared objective types map to methods.
        return handlers[type(action)](ref.model_dump(),**action.model_dump(exclude={"kind"}))

    @server.tool(annotations=write)
    def time(ref: Reference,action: TimeAction) -> dict:
        """Schedule or advance fictional activities and appointments, or continue a recorded time decision. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Advance:game.advance,Continue:game.continue_time,ScheduleActivity:game.schedule_activity,ScheduleAppointment:game.schedule_appointment})

    @server.tool(annotations=write)
    def commerce(ref: Reference,action: CommerceAction) -> dict:
        """Settle a fictional purchase, transfer, refund or accepted currency exchange quote, optionally with explicitly bounded purchase time. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Purchase:game.purchase,PurchaseAndAdvance:game.purchase_and_advance,Transfer:game.transfer,Refund:game.refund,CurrencyExchange:game.exchange,RegisterEconomicEntityAction:game.register_economic_entity,ResolveSpendingAction:game.resolve_spending,RegisterObligationAction:game.register_obligation,EndObligationAction:game.end_obligation,SettleObligationAction:game.settle_obligation})

    @server.tool(annotations=write)
    def enterprise(ref: Reference,action: EnterpriseAction) -> dict:
        """Form or acquire fictional enterprises and change authorized aggregate strategy. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Formation:game.form_enterprise,Acquisition:game.acquire_equity,Strategy:game.change_strategy})

    @server.tool(annotations=write)
    def character(ref: Reference,action: CharacterAction) -> dict:
        """Resolve a configured character effect or an explicit breakthrough decision. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Progression:game.progression,Breakthrough:game.breakthrough,RegisterDefinitionAction:game.register_definition,RegisterCharacterAction:game.register_character})

    @server.tool(annotations=write)
    def system(ref: Reference,action: SystemAction) -> dict:
        """Resolve host awakening from verified evidence, owned credit claims, mission decisions, reward specifications and reward activation. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Mission:game.mission,Activate:game.activate_reward,Specify:game.specify_reward,HostAwakening:game.awaken_host,CreditClaim:game.claim_credit,DailySignInAction:game.daily_sign_in,DiscoverHostSiteAction:game.discover_host_site,ClaimHostSiteAction:game.claim_host_site,StorePurchaseAction:game.host_store_purchase,RegisterHostResourceAction:game.register_host_resource,BuyHostResourceAction:game.buy_host_resource,UseHostResourceAction:game.use_host_resource,RegisterHostResourceAction:game.register_host_resource,BuyHostResourceAction:game.buy_host_resource,UseHostResourceAction:game.use_host_resource,SpecifyHostAwardAction:game.specify_host_award,CompleteHostAwardAction:game.complete_host_award,MoveHostCustodyAction:game.move_host_custody,RegisterHostOfferAction:game.register_host_offer,DecideHostOfferAction:game.decide_host_offer})

    @server.tool(annotations=write)
    def world(ref: Reference,action: WorldAction) -> dict:
        """Establish a world development or manifest a persisted directive. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Develop:game.develop_world,Manifest:game.manifest,RegisterWorldActorAction:game.register_world_actor,RegisterWorldAgendaAction:game.register_world_agenda,RegisterWorldTensionAction:game.register_world_tension,RetireWorldRecordAction:game.retire_world_record})

    @server.tool(annotations=write)
    def narrative(ref: Reference,action: NarrativeAction) -> dict:
        """Record consequential facts, scene anchors and narrative threads. All actions affect only the bound fictional campaign."""
        return dispatch(ref,action,{Fact:game.record_fact,Scene:game.set_scene,Thread:game.record_thread})

    return server
