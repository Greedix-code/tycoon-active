# Phase 9B — isolated implementation and validation evidence (2026-12-14)

## Authority and provenance
Initial main 92cad17a08529e9206e290d1602dbbe7347edd69; implementation checkpoint 4781dc05f7e5d9f4dc94838b11c36d8920027f90; upstream RPG Engine release 0.1.0-rc.1 source 071e4f826a5403a103c2c96e848f5008daad3c97. All five mandatory bootstrap files and relevant Phase 9 design read at pinned commit. Foundations F-001–073 remain closed; no decision ledger, canon, engine lock or infrastructure status change. No deployment, live binding, original campaign database access, fictional campaign state or gameplay. All data in tests synthetic, local disposable PostgreSQL 16, no campaign credentials. Private validation branch validation/phase-9b carries five exact pinned upstream SQL blobs and workflow only for independent fixture execution; no upstream changes. Archive bytes and release integration manifest verification remain open.

## Implemented
- game/isolated-kernel.mjs and game/runtime/run-reference.mjs: exact integer reference calculations, rebates/clawback, portfolio arithmetic, weighted selection/exhaustion, progression, thresholds, calendar and mission/mandate mechanics. 2230 assertions and 729 synthetic draw mappings, independently rerun from GitHub and CI.
- gm/system/effect-adapters-v1.json: structural mapping of all 162 catalog entries with explicit quantitative routes where known and consent/delivery policies. Not full semantic delivery or activation acceptance. Private cadence gap closed under delegated F-045 without altering baseline odds or foundations.
- game/runtime/scenario-tests.mjs, run-scenarios.mjs, scenario-review.md: 190 assertions (186 initial, four additional), early/intermediate/advanced abstract scenarios; calendar leap/year/resume/reserved stop. Candidate retrieval index 22 referenced paths resolved. Not an actual end-to-end campaign scenario.
- game/runtime/install-fixture.sql, manifest.fixture.json: registered test-only nested draw, payment/rebate and period settlement handlers; immutable receipts/lines, independent verification, exact ledger, compact transport. Synthetic attestation is not production authority. Manifest is a validated fixture, not approved production manifest. No live application.
- game/runtime/smoke.sql, portfolio-smoke.sql, run-sql-smoke.sh and engine-source-lock.json: reproducible source-pinned local smoke runner; upstream source blob verification before creating disposable socket-only database. Full source acceptance is not repeated.

## Independent execution
1. validation commit 41d980bcb0b9d28dbe42337551742b0a010e0cc2, run 49320910038, job 151763613788: success. Nested RNG receipt mapping, atomic external payment/rebate, preview rollback, stage/apply, replay, missing mandate rejection, private record visibility, immutable grant protections and independent verifier.
2. Initial extended SQL runs 49321768929 and 49322368614 failed at compilation: escaped dollar quoting in authored SQL, then reserved SQL identifier. Both corrected, rerun on clean fixture; no persistent installation affected.
3. validation commit 696303f2bab3f850efe065c2cc97c056cc201211, run 49322534833, job 151769492852: success. Actual portfolio settlements through original pinned ledger across successive synthetic periods with growing history; expected financial totals, exact replay and duplicate rejection; independent fresh connection verification after final commit.
4. validation commit 2f2e7f93cc9d189ac91ba10b7b301f3ee2bc50cf, run 49323359803, job 151772426337: success. Logs confirm 2230 reference + 190 scenario assertions, pinned upstream blobs, nested RNG/ledger smoke, all four compact portfolio sizes independently verified and fresh connection post-commit verification. Full original receipt retained, wrapper calls original commit and verifier, digest and effect hash equality checked, replay equality and response size checked. No verification bypass.

Raw run 49322534833 (bytes and ms measured in SQL, not connector):
| Rows | Commit ms | Verify ms | Receipt B | Verify B |
|---:|---:|---:|---:|---:|
|10|24.41|6.11|3591|2906|
|100|145.68|42.97|22779|22089|
|1000|1429.53|416.47|214577|213881|
|10000|14474.31|4195.15|2132484|2131783|

Optimized run 49323359803 (same full byte sizes; compact response only):
| Rows | Commit ms | Verify ms | Compact receipt B | Compact verify B |
|---:|---:|---:|---:|---:|
|10|17.20|4.35|936|515|
|100|95.15|30.52|942|516|
|1000|973.93|304.05|947|516|
|10000|9574.67|3025.79|952|516|

At 10000 rows the full receipt exceeds 32 KiB but compact is 952 B; all sizes pass compact target. Latency varies between runs; no causal speedup claim, connector benchmark or SLA. Actual SQL portfolio benchmark uses synthetic homogeneous currency periods without prior immediate payments; edge cases not established by workload size alone. PostgreSQL 16 major verified; patch version not captured.

## Acceptance disposition (game/acceptance.md)
- A partial: coverage, source routing, policy and reference checks; private semantic delivery, world calibration and actual executable effects remain.
- B partial: reference arithmetic and scenario checks; full production readiness, exact progression effects and cascades, FX/consolidation, title/nonfungible valuation and refund edges remain.
- C partial: actual fixture manifest, nested RNG/payment/period, replay/stage/rollback, independent verification, 10–10000 rows and compact response target established. Production authority/visibility and schema negatives, actual refund/title, daily/autonomous scheduling, concurrency/lost reply, restore and complete persistence matrix not accepted. Source blobs not archive byte verification.
- D partial: representative abstract mechanical/narrative desk review and synthetic assertions; integrated end-to-end narrative scenarios and actual fresh-load campaign continuity remain.
- E untouched: independent deployment, live connector tests/permissions/restore, final canon/manifest approval, activation/genesis/play separately authorized only.

## Next — Phase 9C production runtime completion and final isolated acceptance
Replace synthetic credit/payment/period authority with real persisted source identity, account ownership, mandate scopes, eligibility and indexed operating segments. Implement genesis/entitlement issuance, exact activation and qualitative delivery, refunds/clawbacks, ownership/title/FX/consolidation, milestone/AP/evolution, progression and actual daily/autonomous fictional clock. Use one trusted module and original ledger. Complete negative, concurrent, recovery, restore and semantic integration tests; test mixed periods/immediate deductions and actual mandate revocation. Verify pinned archive bytes/manifest, exact production manifest, targeted player-safe projections and complete A–D acceptance. Separate actual connector/load/commit/verify performance and independent installation/permissions/backup restore under explicit authority. Do not promote test installation or authorize deployment/play. Preserve mystery; no foundational redesign.
