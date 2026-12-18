# Bounded launch implementation tracker

Owner-approved E1–E5 scope; no new subsystem or speculative feature. See launch-readiness-review.md and original implementation register. All nine original targets remain open. Integrated runtime validation, deployment and gameplay remain separately unauthorized.

| Work | Status | Concrete remaining gate |
|---|---|---|
| Interface defect | Verified | Resource registration, purchase, retrieval and use now exercised through authorized GM protocol, including exact replay. Other exposed routes and production host binding still require acceptance. |
| E1 Dynamic registration | Partial (definition/character verified; actor test pending) | Immutable journal-based skill/knowledge/ability registration and character initialization implemented; world actor registration added; agenda/tension registration and retirement, methods, location/title/account bindings remain. |
| E2 General effect settlement | Partial | Native delta/floor/modifier/grant transition shared with specified direct character rewards for existing definitions (verified). Existing currency, physical, mastery, resource paths retained. Remaining: novel definitions, general title/currency/quantity and service/access grants, conditional activation and actual pending entitlement completion, evolution capability delivery. |
| E3 Cultivation | Open | Existing time/progression/breakthrough services need formula-based refinement, consent, resource costs and earned recognition; no new cultivation engine. |
| E4 Obligations and eligibility | Partial | Existing commerce, FX, enterprise, cash and refund paths retained; actual recurring obligations, broad consideration, controlled enterprise/FX reference and pending eligibility resolution remain. |
| E5 Objective recognition | Partial | Existing daily/contextual checks and skill recognition retained; contextual evidence/major-event checks and general accomplishment recognition remain. |
| Campaign configuration & launch package | Open | Exact initial binding, operating obligations, scope/authority, schema/grants, host interface, backup/recovery and actual acceptance matrix. |

Latest verified isolated development run: 175/175 (50206986122), source 09e9874b1764e6e8f32cb753e737cf3cc1ca1ce6. No new Python modules or SQL files in this checkpoint. No future content or actual campaign state generated. Preserve test evidence and avoid repeated broad architecture work.

Next implementation: E1 runtime registration and E2 use of those definitions through the same effect settlement; then remaining E3–E5 primitives. Do not count direct-store tests as proof of gameplay dispatch. No target or expansion marked closed until actual requirements satisfied.

Runtime definition/character checkpoint: reused the operation journal for immutable definitions, with per-transaction baseline overlays and sparse unacquired skills. Existing character tables, progression service, and authorized character route handle actual registration and novel mastery delivery. No new tables or modules; no arbitrary state edit. Regression passed. World director registration and runtime methods remain open.

Source commit 09e9874b1764e6e8f32cb753e737cf3cc1ca1ce6; isolated test run 50206986122 succeeded (175/175, 92.199 s). No expansion closed.

E1 actor checkpoint: immutable GM-only world actor registration via existing operation journal, world config overlay, authorized world dispatch, and focused replay/duplicate/authorization/restart regression. New regression pending. No new tables or modules. Agenda/tension registration and retirement remain open.

E1 agenda checkpoint: authorized registration against existing agenda profiles, existing world_agenda table, independent verification and periodic advancement regression. Novel profile registration, tension registration and retirement remain open. Regression pending; restricted production grants remain part of launch preparation.

E1 novel agenda profile checkpoint: optional complete goal/increment/opportunity terms on registration, verified journal overlay and existing timeline settlement. Actor registration CI 50209756798 succeeded. Agenda regression 50209984346 pending at checkpoint. Novel profile regression pending. No new schema.

E1 tension checkpoint: authorized registration against existing conflict profiles, verified persistence and director participation regression. Novel conflict profiles and retirement/resolution remain open. Regression pending; no new tables.

E1 novel conflict profile checkpoint: inline optional profile terms validated by existing director config, verified journal overlay, existing tension settlement and synthetic participation regression. Prior dynamic agenda and tension CI runs 50210337743 and 50210389686 succeeded. New regression pending. No schema changes.

## Consolidated execution directive

User approved six delivery batches: finish E1, then E2, E3, E4, E5, then campaign integration and launch preparation. Internal commits and isolated regressions are not user approval checkpoints. Reuse existing machinery; no new design phase, speculative extensions, or redesign of accepted mechanics. Implement only remaining approved requirements, test through existing authorized operations, and report batch completion or concrete blockers. Do not claim acceptance without regression evidence. Preserve discovery. Integrated runtime validation, deployment, initialization and gameplay remain separately authorized. This directive supersedes granular milestone reporting, not approved mechanical requirements.

E1 retirement/resolution checkpoint: GM-authorized retirement of agendas and tensions via verified journal; existing records and history retained, future checks excluded, unresolved directives must be manifested first. Dynamic conflict profile CI 50211006402 succeeded. Retirement regression pending. No schema changes.

E1 advancement method checkpoint: dynamic method registration reuses typed progression effects and verified definition journal. Registration validates existing definitions and does not apply effects; existing progression operation applies registered effect IDs. Retirement CI 50211704182 succeeded. Regression pending.

E1 economic entity checkpoint: ordinary zero-balance account and unvalued asset registration through existing commerce interface, with explicit owner/control and currency validation. No arbitrary balance issuance or valuation. Synthetic purchase regression added. Method registration CI 50213011350 succeeded; method application verification remains open. Entity regression pending.

E1 binding reuse: existing set_scene/record_thread supports new location identities; discover_host_site binds sites to current scene; register_host_resource/buy/use and custody already support runtime resources. Existing isolated scene, site and resource regressions cover these routes; no duplicate registry required. Added end-to-end dynamic method application and exposed economic registration/retirement receipt fields. Final E1 acceptance pending CI.

E1 accepted: CI 50213752814 and 50214034689 succeeded. E2 started: immutable pending typed character award completion through original specification, existing progression settlement, verified continuation journal and inventory projection. No new schema. Generic domain entitlements and other delivery adapters remain open. Regression pending.

E2: corrected duplicate fixture initialization in pending completion test. Added factual entitlement delivery, distinct from exercise and numeric effects; quantitative currency/mastery cannot be replaced. Regression pending.

E2: factual entitlement CI 50217543617 passed. Character award activation now preserves consent/manual effects pending explicit GM-attested activation evidence; original specification remains immutable. Regression expanded to reject missing consent after definition registration. CI pending.

E2: consent regression 50217952734 passed. Existing evolution automatic delivery and threshold/replay/drift regressions retained. Extended immutable completion to mastery floors awaiting dynamic skill registration, with focused regression. CI pending.

E2: pending mastery CI 50219349808 passed. Added direct asset title settlement through native asset ledger, no fabricated valuation or physical custody. Regression pending.

E2: direct title CI 50219764124 passed. Extended currency award routing to uniquely identified configured issuance and host-controlled accounts using existing cash settlement; ambiguous or missing accounts remain pending. Regression pending.

E2: alternate currency routing CI 50220768959 passed. Extended existing complete_host_award to settle the immutable pending currency specification when unique configured issuance and host accounts exist (eacb8b73451584411d41708fa7329f60ccc34cd7). Added isolated direct/deferred currency settlement, replay and persistence regressions (64acd85d2ccfa77d82c9510028a758d0807c1fd7). New regression results pending; do not close E2 until verified and initial category coverage confirmed.

E2 COMPLETE: corrected disposable fixture commit bc308d30556f0e5c857f4810a6bb06a9078a7ab2, isolated CI 50221865278 passed. Initial category mapping reviewed: automatic intrinsic attributes, exact currency, mastery/character effects, nonliving physical lots, direct title and factual knowledge/service/access/capability entitlements. Actual domain exercise, transformations and resource conversion remain with the approved subsequent domain batches; never substitute factual terms for a quantitative effect. No new subsystem. E3 cultivation implementation begins next; integrated validation remains separately authorized.

E3: began cultivation by extending native continuous rate policy with exact cultivation aptitude factors and the approved guided multiplier, applied only to declared positive resource outputs, retaining ordinary input costs. Commits 01859bc6765c75783ff092e4c3889bb723ee6bc9, a2b6ca06b654e927d0c3c1c14d6cd20745368384; disposable independent/guided output and cost regression 50786931b60f89b515f68724aec2a119be10534f. Combined CI pending. Next: dynamic continuous method binding, realm/stage boundaries and consent, capacity/foundation and resource conversion, independent recognition. No new runtime or future realm catalog.

E3: cultivation exact-rate/cost regression CI 50222357552 passed. Runtime registration now supports acquired cultivation methods and zero-initialized path resources through the existing verified definition journal, with learned knowledge prerequisite and native scheduling bindings. Atomic implementation and isolated regression commit 1d85c97924864004c68ec600b3ad0a20e66d0a6e; CI 50222666022 pending. Next: formula-based realm/stage transitions, consent and reconsideration, capacity/foundation, conversion and recognition. No live state or future catalog.

E3: dynamic method CI 50222666022 failed only in new fixture (incorrect store method name), corrected to apply_progression. Added formula-derived major realm registration through existing immutable definitions/effects and reserved breakthrough operation, learned prerequisites, exact preceding realm, law prerequisite where applicable, capacity and initial reserve, and explicit reconsideration of declined cultivation offers. New synthetic regression pending. Minor-stage automatic effects, halt boundary, resource conversion and independent recognition remain open.

E3: dynamic method and major realm/consent CI 50223157360 passed. Added chronological minor-stage boundaries and automatic intrinsic benefits within continuous progression, and nonblocking halt of eligible cultivation activity at major boundary (including exact overshoot and unchanged costs). Expanded synthetic regression; verification pending. Remaining: resource conversion, foundation/capacity recovery and independent recognition.

E3: minor stage and nonblocking cultivation halt CI 50223590705 passed. Extended existing resource offer/purchase/custody/use service to support cultivation resource conversions, with immutable method yield, learned compatibility, guided output, exact consumption, minor-stage effects and replay. Synthetic regression pending. Award-lot conversion, earned recognition, reserve recovery and foundation transformations remain open.

E3: extended immutable physical award specifications with optional exact cultivation conversion terms, and reused owned lot consumption for both award and store provenance. Synthetic awarded-resource partial consumption/replay regression added. Store conversion CI 50224193590 still pending at start of this slice. No new inventory or schema.

E3: store conversion CI 50224193590 passed. Added acquired reserve recovery method with exact rate and actual capacity through existing chronological scheduling; no aptitude/System output multiplier on mere recovery, halt at capacity without blocking world time. Extended existing cultivation regression. Awarded-resource and recovery CI pending. Foundation integration and independent recognition remain.

E3: awarded resource CI 50224489713 and reserve recovery CI 50224731369 passed. Foundation acquisition uses existing immutable grant/ownership records; integration/refinement uses prospectively registered state transitions, exact prerequisites/costs/effects and existing breakthrough consent. Added synthetic acquisition, rejection, decline/reconsideration, refinement and replay regression. Independent progression recognition remains open; foundation regression pending.

E3 independent recognition: existing earned mastery ledger recognizes cultivation practice minor-stage crossings (5 XP each) and consented major-realm crossings (25 XP each), with stable path/stage identities, existing host settlement and replay protection. Direct effects and resource grants remain excluded. Extended synthetic realm regression; isolated CI pending. Foundation run 50225417335 reported successful in handoff. E3 remains open until verified.
