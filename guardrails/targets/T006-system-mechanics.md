# T006 — System Mechanics

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Configurable rewards, missions, achievements, activation and evolution.

## Completion criteria

- Design: Specify System configuration, eligibility, generation, delivery, consent and evolution.
- Implementation acceptance: Demonstrate configured rewards and progression of missions, achievements and System evolution with correct settlement.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### SY-01 — Configurable System

Campaign package defines enabled System capabilities, triggers, reward sources/classes/tables, eligibility, probability transforms, grant/activation policies, mission/achievement definitions, evolution thresholds and any spending benefits. System may be absent or use entirely different mechanics. Shared engine owns eligibility evaluation, entitlement identity, random selection, source-linked settlement, delivery state, repeat protection and progression. No hardcoded Tycoon II percentages or reward catalog.

A settled activity, payment, period or milestone emits a typed fact with stable source ID. System evaluates only configured qualifying rules against actual state and source facts; external spending benefits settle atomically with the payment (T004). Distinguish entitlement, selected result, delivered grant and activation. Automatic effects route through the owning domain (currency, ownership, attributes, abilities, conditions); no parallel source of truth. Qualitative effect specifications remain concise prose plus typed mechanical consequences where applicable. An effect cannot promise an unrecorded mechanical benefit.

### SY-02 — Randomness and creative rewards

Use independent named deterministic random streams with private seeds and durable counters/receipts, versioned selection rules and exact integer-weight sampling. Persist the stream change, frozen input/eligible set and result atomically with the qualifying action. Never reroll on retry, silently discard outcomes, or use current player needs as an undisclosed bias. Campaign may select a fixed grant, weighted item, classification followed by GM-created content, or another reviewed generator. When creative input is necessary, persist the completed draw and pending specification with its source and constraints. Return only the guidance needed by the GM to supply an impartial valid specification. Validate and freeze it on acceptance; settle delivery once. Voluntary activation, transformations or consequential commitments remain pending until actual consent. No invented mechanical caps, forced activation, or additional draws merely to resolve a rejected specification.

### SY-03 — Missions, achievements and evolution

Store mission instances with offer/acceptance state, fixed terms, objectives, deadlines if applicable, progress evidence and reward eligibility; evaluate qualifying events against objective rules. GM supplies creative mission framing and material facts when needed; automatic issuance or selection follows campaign cadence, not arbitrary GM preference. Achievement identity and qualifying source prevent duplicate credit; distinguish one-time and explicitly repeatable rules. Engine processes earned progression/evolution thresholds in order, including crossed thresholds, and applies unlocked features with the configured source and consent requirements. Terminate derived effect chains through deduplication and validated acyclic dependencies or bounded interruption. Pending creative requirements are durable, not an excuse to reroll or invent completion. Return player-visible offers/grants and necessary decisions without revealing private tables or random seeds.

### Acceptance examples

Two distinct System configurations, including a disabled capability; exact trigger settlement and duplicate rejection; weighted draw replay and rollback; pending creative reward and consent-controlled activation; mission completion by delegated action where allowed; one-time achievement and multiple crossed evolution thresholds; configured System benefits cannot duplicate title, cash or attribute state.

### Integrated contract — triggers, randomness and delivery

Register typed source-fact contracts for commerce/refunds, activity completion/thresholds, period boundaries and world/narrative accomplishments. A trigger instance is unique by rule ID, source ID and configured occurrence scope; evaluate in stable order. Keep entitlement/selection/delivery/activation statuses separate. A generated specification may carry prose plus typed grants; validate target, scope and parameters against the frozen selected outcome. Route each effect through the relevant domain within the coordinator transaction. Receipt links the exact source, selected outcome, immutable specification and applied child IDs. Already selected outcomes are not rerolled when later delivery requires correction, clarification or consent. Automatic financial benefits and their triggering postings settle atomically; a creative optional grant can remain pending without blocking unrelated play. Only mark delivery complete when the actual required effects exist.

Use a shared engine RNG service, not independent ad hoc Python random calls in domain handlers. Per-campaign private seed, named stream, versioned deterministic pseudorandom algorithm, monotonic counter, unbiased integer sampling and receipt of stream/counter/purpose/selection input/output; no draw during preview or read. Advance counter and record result in the transaction that accepts the outcome. Domain-separated streams for distinct purposes (including world/director) prevent unrelated actions from perturbing them. Preserve deterministic draw order for equivalent chronological work; algorithm/version changes require migration review. Prevent trigger recursion by explicit source eligibility and unique rule/source keys, plus a bounded same-tick drain. Generated rewards/benefit credits are not automatically qualifying spending facts. Campaign defines any intended derived trigger explicitly.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Added shared private per-campaign HMAC-SHA256 deterministic RNG with named streams, exact integer-weight rejection sampling, durable counters and private frozen draw receipts, applied atomically with the source operation and independently verified. Initial System rule handler evaluates configured direct progression effects, selects source-unique entitlements, and supports explicit activation through the existing progression service. Creative outcomes remain pending specification; no reroll. No seed or weights exposed in reward views. Initial RNG/reward tests PASS 5/5; full suite 70/70 (cfc76d9a4b86329c77c891c76c47529b6a5b1c71, Actions run 49934544683). Other source facts (including activity completion), creative specification validation, automatic delivery, currency/rebate grants, missions, achievements, evolution and authenticated authority remain outstanding. Synthetic values only.

2026-12-16 — Direct progression-triggered rewards now support automatic atomic delivery or explicit activation, as configured. Creative outcomes freeze a campaign-defined allowed effect set; GM supplies bounded narrative name/description and selects a permitted mechanical effect. Accepted specifications cannot be replaced, do not consume RNG, and still require explicit activation. No arbitrary mechanical grants from prose. Delivery/specification tests PASS 2/2; full suite 72/72 (faa80e03762b3fc4f575e286a6f76a8443e29777, Actions run 49935503871). Activity/commerce source integration, automatic creative delivery, more flexible typed specification schemas, missions, achievements, evolution and production authority remain outstanding.

2026-12-16 — Implemented configured genuine external spending benefits with explicit fictional issuance accounts, exact rational rates and floor rounding, frozen original entitlement, cumulative net-consideration refund adjustments and balanced child postings in the original payment transaction. Eligibility is based on configured payer owner/currency/purpose, never transfer or predicted rebate funding. Insufficient reversal funds block atomically. Overlapping rules reject rather than silently stack. Spending benefit tests PASS 4/4; full suite 76/76 (c2141ed6f652dfec2b4c5910aceb2e6f87c28963, Actions run 49936331532). This slice does not implement general currency reward delivery, obligation recovery, missions or evolution.

2026-12-16 — Implemented one-time configured missions (offer/accept/decline) and achievements, evidence-linked progress from direct progression and scheduled completion sources, automatic fixed progression completion effects and independent count/delivery verification. No credit before mission acceptance; generated effects are excluded from recursive credit. Mission/achievement tests PASS 3/3; full suite 79/79 (83dc0a7f81a885dabccdc99fea9d0981f761cdcd, Actions run 49937283977). Automatic mission cadence, deadlines, repeatable instances, weighted/creative milestone grants, generic activity reward selection, general currency rewards and evolution remain outstanding. Delegation fixture binds completion to beneficiary; authentic delegation authority remains an integration requirement.

2026-12-17 — Configured System evolution from completed mission/achievement evidence. Points derived from authoritative milestones rather than maintained as another balance. Multiple crossed stages settle in threshold order at the actual completion tick, with unique source-linked automatic progression effects and independent verification of crossings and delivery. Direct and scheduled completion pathways share this logic. Evolution tests PASS 3/3; full suite 82/82 (172987cc55d9762a5ed5e39d5879edd1d1116f75, Actions run 49938131474). Consent-controlled evolution effects, feature gating beyond delivered character effects, automatic mission issuance, deadlines, repeatable objectives, generic reward triggers and general currency grants remain outstanding.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. No production readiness or exhaustive domain coverage claimed.
