# Foundational reliability and simplicity audit — 2026-12-14

Scope: reviewed F-001–F-073 and all 19 campaign repository files at a90a9dcb3efed751581eab72b6a9923c1ee5d4bd, plus pinned upstream runtime, game-pack, operations, GM integration and acceptance contracts at 071e4f826a5403a103c2c96e848f5008daad3c97. Read-only source review; no runtime tests or deployment. Findings/recommendations, not new approvals or governing rules.

## Findings

- Foundations are coherent; retain independent engine, exact persistence, independent economics/world standards, genuine rewards, delegation and streamlined narrative. No material foundational reversal identified.
- Actual implementation is documentation only: no campaign manifest, modules, private reward/bible content, executable deployment workflow or live binding. All 73 decision IDs present; standard/premium/supreme and family weights each sum to 10,000.
- Bootstrap 982 whitespace-separated words, handoff 285 at reviewed commit; System specification 4,475 words. Large overlapping review documents, stale stage directions and duplicated summaries risk drift. Before launch, resolve into single governing modular sections plus concise generated/derived routing, preserving approval history.
- Core scheduler acceptance documents a 1,000 automatic-task per-drain safety limit; do not schedule one monthly task per enterprise for F-066's 10,000-enterprise workload. Use portfolio-level due boundary with internally batched settlement; prove actual compatibility, capacity and recoverability.
- Core is not a campaign-rule interpreter; module handlers trusted, top-level schema validation only. Campaign must enforce nested semantics, eligibility, authority and visibility. Do not treat runtime design-contract quote descriptions as actual preview support; rpg.resolve only rollback-validates.

## Phase 9 recommendations

- Prefer one event/time pipeline and one common reward/entitlement settlement path; reuse ledger. Automate deterministic effects; keep creative decisions with GM. Avoid separate simulator for every feature.
- Freeze reward inputs, ensure all 81 combinations and non-wasteful exhaustion handling, preserve every eligible tier at extreme Luck, and make achievement/AP/evolution cascades unique and recoverable.
- One attribute derivation; meaningful skill/knowledge records, no per-skill per-tick updates. Test stacking, rapid advancement, numeric range/precision and large catalogs.
- Monthly aggregate business models with immediate actual payments, exact funding, refund and rebate semantics; reconcile mixed currencies, partial periods and consolidation. No invented market simulation.
- One clock, due-event batches, stable event identities, lawful concurrency, no skipped daily/monthly checks or player-decision boundaries. Scope offscreen developments by relevance, not population-wide simulation.
- Normal load/commit/verify; stage only when durable accepted intent requires it. Benchmark calls, payloads and actual latency separately for normal turns and settlements. Verify independent installation, permissions, archive bytes and private backup restore before launch. Test end-to-end gameplay and cross-chat continuity, not just components.
- At finalization remove stale guidance from active routes and record a compact handoff/checkpoint and chat segmentation policy; no auto upgrades.

No mechanic changed by this audit; implementation choices must remain within F-001–F-073 and separately authorized deployment/play gates.
