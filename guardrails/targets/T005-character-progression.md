# T005 — Character Progression

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Automated attributes, skills, abilities, advancement and conditions.

## Completion criteria

- Design: Specify shared progression, conditions and campaign-specific rule boundaries.
- Implementation acceptance: Demonstrate correct advancement and condition changes under configured rules without manual GM calculations.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### CP-01 — Character model and campaign rule boundaries

Shared engine manages stable character identities, attribute definitions and base values, source-linked modifiers, skills and mastery, abilities, resources, conditions and advancement state. Campaign supplies names, units, initial values, rank/realm structure, formulas, thresholds, method compatibility and advancement conditions. Do not impose a universal level, nine attributes, cultivation ladder or ceiling across campaigns. Typed definitions identify permitted numeric ranges, precision, applicability, stacking order and duration. Compute effective values from base plus authorized modifiers using the configured order; replacing a modifier cannot accidentally stack it. Keep permanent, temporary and effective values distinguishable; only persist derived values if mechanically maintained.

Skills and knowledge are distinct: mastery reflects actual competence; knowledge records subject, scope/depth and source, with transfer or application governed by configured rules. Abilities and techniques have defined scope, limits, activation requirements and provenance. Health/condition state supports severity, actual resource use, recovery and expiry according to campaign mechanics; do not require mundane needs meters or a detailed combat engine.

### CP-02 — Progression operations

Activities from T003 supply actor, type, elapsed compatible time, method, resources, relevant circumstances and completed work. Engine resolves the configured gain formula, consumes resources once, updates accumulators, detects thresholds and emits advancement facts. Process intervals up to a threshold when changed rates or consent affect further work. Concurrent activities use explicit compatibility rules; no duplicate credit. Direct awards, learning, practice, breakthroughs and conditions share the same application/validation path. Major transitions requiring player consent or creative circumstances become recorded decision boundaries rather than automatic forced changes. GM may establish genuine qualitative discoveries, circumstances or outcomes; engine calculates all mechanical consequences that are specified by rules.

Use declarative tables and parameters for common progression models; reviewed typed Python callbacks for exceptional campaign-specific algorithms. Callback inputs are read-only state and authorized intent; output is validated domain changes, not arbitrary database writes. Exact formulas belong to campaign modules, not shared engine. Combat resolution remains GM judgment using actual capabilities and fictional circumstances; engine supplies relevant facts, applies established outcomes and condition changes, and does not scale opposition to the protagonist.

### Acceptance examples

Two different configured attribute/rank schemes; temporary modifier expiry without drift; repeated reward application rejected; compatible learning/cultivation intervals and resource depletion; threshold crossing with changed rate and reserved breakthrough; knowledge does not silently become mastery. Verify exact progression, no arbitrary ceiling and no GM arithmetic.

### Integrated contract — progression effects and duration

Use stable actor and definition IDs for all state. A progression application identifies source, target, affected attribute/skill/resource/condition, typed amount or state transition, and effective interval. Domain validates permitted definition, stacking/replacement, prerequisites, resource availability and consent. Persistent modifiers carry source identity and expiry; expiry changes effective values once. Campaign definitions declare exact rounding, threshold semantics and remainder preservation; no floating-point money or progression where exact accumulation is required. The progression service reports its earliest rate-changing boundary to T003 and emits actual completion/threshold facts to T006. Award delivery and ordinary practice use the same domain application path; no duplicate credit through separate System-owned statistics. Creative qualitative capability facts remain scoped and source-linked, not guessed numeric bonuses.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Initial relational character state, configurable exact numeric attributes/skills/resources/conditions, automatic rank thresholds, source-linked configured effects, atomic resource costs, separate knowledge/ability grants, additive temporary modifiers with slot replacement and tick-based expiry views, shared transaction and independent verification. Two synthetic schemes. Initial integration tests PASS 4/4; full suite 56/56 (28f3aaeff42e2374526afd214e84fbcbc8cd1cb9, Actions run 49929108937). Activity-derived gains, rate-changing expiry boundaries, reserved breakthroughs, runtime initialization and System delivery integration remain outstanding. No universal stats or ranks imposed.

2026-12-16 — Bound scheduled activities to configured completion effects, reusing the direct-award transition and persistence path. Completion sources derive from campaign/activity/tick, not request identity. Concurrent activities apply effects in chronological order; modifiers use actual completion time. Resource failure rolls back the authorized segment, and independent verification checks actual applications and character state. Activity integration PASS 3/3; full suite 59/59 (ea73b04a5335c5275ed75c7b5ec6e674a8f11686, Actions run 49929996915). Continuous rate-changing progression, resource-exhaustion interruption, reserved breakthroughs, initial campaign import and System delivery remain outstanding; completion effects are not a substitute for those mechanics.

2026-12-16 — Configured breakthrough prerequisites and reserved-effect protection, eligible options in character view, explicit durable offer and separate accept/decline operations, stable one-time source identity, rechecked eligibility on acceptance and atomic delivery via the existing progression service. Offers are nonblocking and never auto-activate; direct effect and activity routes reject reserved effects. Breakthrough tests PASS 3/3; full suite 62/62 (fcd1a7891e2ace23fdb20502a418806b86fc4ee7, Actions run 49931222394). Automatic threshold-triggered offers and time-interrupting breakthroughs, continuous rate-driven accrual and depletion boundaries remain outstanding. Authority references are synthetic fixture inputs pending T009/T010 integration.

2026-12-16 — Implemented continuous progression methods with exact aggregate deltas, configurable effective-stat rate steps, activity starts/ends and temporary modifier expiry boundaries. Completion effects now execute in the same chronological in-memory plan. When an aggregate numeric constraint prevents the next whole tick, stop the affected work, record a durable interruption, and continue remaining authorized time only on explicit continuation; halted work does not claim completion. No per-minute loop. Continuous progression tests PASS 3/3; full suite 65/65 (592eecf0caf214f90a7f7bfb6f00700b1f97a417, Actions run 49932115507). Continuous interval identity is source-linked to actor, active activities and actual interval; equivalent segmentation preserves numeric results, not the number of interval receipts. Recovery/restart of halted work, automatic breakthrough offers and more complex campaign formula callbacks remain outstanding.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. No production readiness or exhaustive domain coverage claimed.
