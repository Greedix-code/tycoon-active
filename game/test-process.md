# Test process and evidence register

Current as of 2026-12-14; backfilled from pinned main 2bd5e6a4d76551d40f5859aaf84d60cf2b42a30d. This is the authoritative **current coverage and test planning index**, not a new approval gate or substitute for detailed evidence. game/acceptance.md owns requirements; design/phase-9*-evidence.md and exact CI runs own historical results. Older "remaining" lists are historical snapshots, not current work orders. Testing only: no live campaign, old database, gameplay, automatic upgrades or repeat upstream acceptance.

## Required process

1. Before planning tests, read this file and identify the existing coverage ID, tested scope, evidence and any genuine remaining requirement. Load historical detail only when necessary. Reuse accepted evidence; do not restart a phase because a new chat begins or a historical list says open.
2. Classify the work: NEW (untested requirement), REGRESSION (specific changed dependency or reproducible failure), or REUSE (covered, no material change). Record a concrete trigger and affected assertions for any retest. A new phase, elapsed time, larger cumulative check count or missing recollection is not a trigger. Do not rerun a completed standalone benchmark, audit or random branch merely to obtain another pass.
3. Execute the smallest sufficient test plus normal integrated CI when modifying executable code. Existing automated smoke tests may run as regression safeguards; this is not a new acceptance workstream. A full suite/benchmark is justified only by a material cross-cutting change, demonstrated problem, explicit owner request or actual environment-specific acceptance requirement. No testing for a documentation-only edit except content/path/readback validation. Never skip integrity checks or pinned runtime verification.
4. Capture exact tested commit, runner/environment, command or source path, run/job ID, observed pass/fail counts, actually exercised conditional cases, relevant measured timing/bytes, defect and correction, and unresolved scope. Verify success from actual output; a queued run is not success. Random cases missing in a later run do not erase valid earlier coverage when their behavior and dependencies are unchanged. Do not force production-like outcomes or select seeds.
5. Before promotion, verify exact executable blobs against the successful tested commit. Update this register and handoff in the same promotion: add run evidence, update affected coverage rows only, keep earlier evidence accessible, and explicitly identify the next genuine gap. Record failure as failure until fixed and verified; never silently replace history or inflate cumulative counts. Report PASS/FAIL and next action to owner. A conditional or narrow pass is not proof of an entire gate.
6. For changed code, assess impact at the feature/dependency level. Keep historical passes intact; mark only affected current coverage REGRESSION DUE until verified. Use targeted fixtures that include the changed behavior. For scale, compare existing measurements before planning a new run; require a concrete capacity question and a representative implementation/environment difference. Do not promise launch readiness from reference fixtures alone. No deployment or live test without separate explicit authority.

Status meanings: PASS = verified for stated scope; PARTIAL = stated subset passed and a named residual remains; OPEN = no adequate evidence; BLOCKED = requires missing authority/artifact; REGRESSION DUE = known material change/defect requiring specified retest. PASS is scoped, not permanent immunity from regressions. Do not count an OPEN item as a failed executed test.

## Completed coverage and remaining boundaries

Stable IDs below are used in plans and handoffs. Evidence phase means design/phase-9<letter>-evidence.md (phase 9 means design/phase-9-evidence.md). See run history for exact refs.

| ID | Status | Verified scope / evidence | Residual or disposition |
|---|---|---|---|
| T-01 | PASS | Upstream release acceptance retained; pinned source blobs and release metadata checked (9B, 9D, 9O) | No upstream retest absent concrete deficiency. Archive-byte/in-archive pin separate T-24. |
| T-02 | PARTIAL | Foundation IDs, modular canon, 162 catalog IDs/81 cells, repeatable option/weights (9); adapter structure (9B,C) | Full semantic calibration/qualitative delivery and final pack approval remain. |
| T-03 | PASS | 690 initial reference assertions; 2230 reference + 190 abstract scenario assertions, 729 draw mappings (9,9B) | Reuse reference baseline; D integrated scenarios separate T-23. |
| T-04 | PASS | All four reference enterprise sizes 10/100/1000/10000 (9,9B) | No repeat reference arithmetic; specific new accounting behavior only. |
| T-05 | PASS | Actual PG16 homogeneous portfolio fixture 10/100/1000/10000, sequential periods, original ledger, exact totals, replay and fresh verify (9B) | Historical fixture baseline complete, not the later candidate or live connector benchmark. |
| T-06 | PASS | Compact fixture commit/verify all four sizes, full receipt and verifier preserved (9B) | Reuse baseline; no repeat standalone transport exercise without change. |
| T-07 | PASS | Candidate finance/refund, currency/FX, whole title, direct/nested equity, independent expenses/refunds, funded dividends, actual personal whole-title barter and later agreed basis (9C,F,G,O,P,Q,R,S) | Distribution/barter extensions, noncontrolled authority lifecycle, graph/settlement edges T-21. |
| T-08 | PASS | Candidate monthly/early close, funded reserves, immediate deductions/refund, splits and control transition; actual independent invested operation with zero rebate (9C,H,O,Q) | Controlled nested month close, mid-month equity disposal and post-close refund/debt edges T-21. |
| T-09 | PASS | Candidate genuine System draws/delivery, numerical reward effects, voluntary consent and mastery; method comprehension, actual material portions/work (9C,D,K,O) | Qualitative reward effects/other learners/custody T-20. |
| T-10 | PASS | Candidate training/learning, cultivation/realm/Qi/foundation, safe prepared breakthrough, actual premature success/failure and recovery (9D,N,O) | Partial-preparation risky/high-law scope and related effects T-20. |
| T-11 | PASS | Candidate missions, independent day/event streams, optional settlement and actual nonmission fulfillment; all 5 cases (9E,H,O) | Broader narrative adaptation not an automated simulation. |
| T-12 | PASS | Candidate cumulative achievements/evolution, actual C/D/I/K and W/B first attainment (9E,G,O) | W automatic reconciliation/nested valuation T-21. |
| T-13 | PASS | Candidate independent/delegated task execution, reserved decisions, revoked ancestor guard and independent fortune (9E) | Integrated narrative/delegated financial scenarios T-23. |
| T-14 | PASS | Strict atomic genesis, nine actual draws, guaranteed introduction and ordinary context; persisted strict opening with all nine genuine rewards delivered and actual ordinary purchase verified (9I,O; targeted strict opening test) | No actual campaign opening yet. |
| T-15 | PASS | Candidate evidence-bound capability types through stage six, stage-five inventory, five advanced frontier operations incl actual tool placement and second-frontier composition (9I,J,L,O) | Borrowed/fungible custody, higher-law method execution T-20. |
| T-16 | PASS | Candidate persistent condition, Constitution recovery, ordinary healing, decisive and genuinely uncertain conflict, reserved boundaries (9M,O) | Critical/advanced condition and threat effects T-20. |
| T-17 | PASS | Candidate exact context reads, scalar player allowlist, liquid/portfolio/opening/capability/inventory/method/material/frontier/monitor/condition/risk projections; stale monitor rejected (9D–N) | Full role/disclosure and status integration T-23. |
| T-18 | PASS | Candidate fresh independent verification, concurrent identical retry, disposable all-table digest/ACL dump and restore (9C–S) | Strict fixture restore verified in targeted opening test; independent external recovery T-25. |
| T-19 | PARTIAL | C06: T-04–06 baseline plus current candidate small mixed-period/early-settlement correctness (T-08) | Do not repeat all four baseline sizes. Current candidate has different registration/reserve/period/verification paths; if capacity acceptance remains necessary, target those changes and growing history with existing benchmark as comparator. Final environment E04 separate. |
| T-20 | PARTIAL | Reward, progression, condition and custody subsets T-09,10,15,16 | Higher qualitative material/method effects, temporary/related effects, other willing learners, authorized borrowed/fungible custody, critical/condition constraints, partial-preparation risk. |
| T-21 | PARTIAL | Economy T-07,08,12 plus 9P nested ownership and consolidation; 9Q actual funded independent minority operations, management authority, immediate expense/refund, early and monthly close, zero rebate/controlled count, ancestor obligation guard; 9R actual independent and controlled funded pro-rata distributions, cumulative closed-profit limit, immediate holder and outside share, zero rebate; 9S actual personal whole-title barter, agreed and separately resolved monetary basis, exact title and rebate settlement | Automatic W review; corporate/mixed/fungible barter fixture and unwind/refund; distribution schedules/pass-through dividend earnings/record-date or cross-period adjustments; controlled nested operating-close/cycle/overlap edge fixtures, shared-parent/cross holdings outside forest, management succession/revocation, mid-month equity disposal, post-settlement refund/debt and future obligation cancellation edges. |
| T-22 | PARTIAL | Strict opening persisted, all 9 drawn reward units delivered, ordinary purchase and actual dump/restore with full table digest equality passed (targeted strict opening test) | No organization reward occurred in this genuine draw sample; do not reroll to chase it. |
| T-23 | PARTIAL | T-03,13,17,18 reused; three representative actual PG16 integration checkpoints passed: early purchase + genuine voluntary draw, middle delegated expense + independent outcomes and stale writer/privacy, advanced earned capability + fresh connection verification (targeted T-23 run below) | Live connector/cross-chat continuity and semantic role/disclosure/world narration remain environment/GM acceptance; no repeat of passed isolated checkpoints absent deficiency. |
| T-24 | BLOCKED | Source blobs and release metadata matched lock | Actual pinned archive bytes and internal integration manifest source pin not independently verified; connector text/metadata insufficient. Final exact manifest/canon approval pending. |
| T-25 | BLOCKED | No authorized live deployment | E01–E05 independent destination identity/permissions, exact installation, external backup/restore, actual connector performance and owner review; deployment, activation and gameplay distinct. |

A–D remain partial; E not authorized. Acceptance clauses are not silently waived. T-19 is a distinct later-candidate capacity question, not a claim that original enterprise testing was never done.

## Recorded scale baseline (T-04–06)

Verified from original job 151772426337, run 49323359803, exact validation commit 2f2e7f93cc9d189ac91ba10b7b301f3ee2bc50cf; PG16 isolated socket-only. Actual original ledger settlement and compact wrapper using full commit/verify digest equality; homogeneous currency, no prior immediate payments; SQL timings not connector SLA.

| Enterprises | Commit ms | Verify ms | Full receipt B | Compact receipt B | Compact verify B |
|---:|---:|---:|---:|---:|---:|
| 10 | 17.20 | 4.35 | 3591 | 936 | 515 |
| 100 | 95.15 | 30.52 | 22779 | 942 | 516 |
| 1000 | 973.93 | 304.05 | 214577 | 947 | 516 |
| 10000 | 9574.67 | 3025.79 | 2132484 | 952 | 516 |

All four passed. Earlier raw run 49322534833 / job 151769492852 remains in 9B evidence. Baseline closed; not to be listed as unperformed. E04 is an actual environment measurement, not permission to repeat the isolated baseline.

## Run history — latest successful evidence per phase

Backfilled from exact pinned phase reports; 9B original compact job log independently reread during register creation, and 9O successful log retrieved during previous implementation. Other rows are transcriptions of previously recorded verified evidence, not fresh reruns. Counts are per run, NOT additive across phases; conditional assertions vary. Intermediate and failed runs (including fixes) remain in linked evidence. All integrated candidate runs use disposable PG16 and pinned upstream SQL; no real campaign data.

| Phase | Exact validation SHA | Run / job | Observed checks / new scope |
|---|---|---|---|
| 9 | c45a14c980e87031f5872f2327921b8226d9de17 | offline reference | 690; catalog structure, exact arithmetic |
| 9B | 2f2e7f93cc9d189ac91ba10b7b301f3ee2bc50cf | 49323359803 / 151772426337 | 2230 reference + 190 scenario; all four SQL scale sizes and compact transport |
| 9C | 952e2c7f0c87df802f6df3eda3083d8782bee5d8 | 49330283820 / 151797236234 | 71; finance/System/period/progression/reward, retry/restore |
| 9D | e2887575274afbf0805a1d9cbb44208f93015d60 | 49333113849 / 151807445836 | 105; cultivation, targeted retrieval, genuine work consumption |
| 9E | ee286035d6c83434ee79038816890e30cf6a9ab8 | 49337066214 / 151821650082 | 158; mission, achievement, independent/delegated world |
| 9F | fd96278526b8ffb399765281b6d6c4b457f23ec2 | 49340082760 / 151832601538 | 194; control, FX, opening cash, title/liquid |
| 9G | 3f8e433a83da1a65b9fc2e45c18bf7a868d85224 | 49342921566 / 151842873479 | 218; equity, portfolio, W/B |
| 9H | 173c8cbea9cd8046c15f3f5a27afa4f9fe3821aa | 49344718780 / 151849294160 | 244; operating splits, all 5 event cases |
| 9I | d8c2e295b8981f4deaa6dbcd95692d9e7cc03c9f | 49347190012 / 151858185810 | 268; strict genesis, evidence-bound capabilities |
| 9J | 7a488e98154232ac2ee9a44c83250aabe5fd92af | 49348662133 / 151863504039 | 283; inventory and physical projection |
| 9K | 9e138b26246e154d9da3501afbb3ee7cec380ff1 | 49351068748 / 151872189712 | 303; comprehension, portions, actual assimilation |
| 9L | db5cf4ef18fbed8b0f3323b38feb76880d6263d3 | 49352688879 / 151877982577 | 333; all 5 frontier kinds, second frontier, monitor |
| 9M | 9a504771d83cb93279befdc1d35846f8b1c2065b | 49356564100 / 151891869326 | 357; condition, healing, conflict |
| 9N | 1eddcdf71e1a1eac3f83aa6a4daefc9e4a84a3b5 | 49358411809 / 151898478055 | 373; 1 success/2 failures, risk and recovery |
| 9O | 771edf00924fad3fa231ecb1bb1f80d1cb96704e | 49359430880 / 151902117240 | 402; early settlement, control change and monthly reconciliation; 47/47 executable blobs matched promoted main |
| 9P | 105b63b5d5b8e1a2d450541d562a3d1174cfb33f | 49365578854 / 151924208366 | 388; 11 subsidiary checks, 2 purchases/1 disposal, 347-byte consolidated report body; 48/48 executable blobs |
| 9Q | 332e1ac31f680b43fc2caf455759035998094698 | 49369734044 / 151938996772 | 404; 11 independent operations checks, 2 settled lines, zero rebate; 49/49 executable blobs |
| 9R | 329164f23a6d748d346b0bbb1e8534aa74077b0b | 49382907403 / 151986079749 | 453; 10 distribution checks, actual controlled/independent payouts, zero rebate; 51/51 executable blobs |
| 9S | b7ef454fa38de4e828af5c7608e535c193e56b10 | 49384406673 / 151991443414 | 432; 15 barter checks, 2 actual title swaps, known/later confirmed basis; 53/53 executable blobs |

Latest integrated suite source: game/candidate/run-smoke.sh and invoked SQL files. Current candidate Phase 9S, exact validation SHA b7ef454fa38de4e828af5c7608e535c193e56b10; promoted executable blobs matched. Historical register creation was documentation-only. Original per-run detail remains in design evidence. For future results append or update scoped row and record phase/run SHA, job, assertion scope, outcome, defects, measurements and residuals.

## Phase 9P test disposition

NEW T-21 nested funded corporate equity, inherited control and consolidated valuation; 11 actual new checks passed. REGRESSION T-07/08/12/17/18 because historical ownership predicates affect eligibility, reserve guards, valuation and reporting: normal integrated CI passed. REUSE T-01/04–06 and previously verified T-11 conditional cases. No standalone benchmarks, upstream acceptance or random-branch reruns. Remaining tests must address specific graph/operating boundaries and independent noncontrolled settlement. See design/phase-9p-evidence.md.

## Phase 9Q test disposition

NEW T-21 independent funded minority enterprise operations and zero rebate: 11 new checks passed. REGRESSION T-07/08/12/18 due to shared payment, refund, segment/period, control count and recovery dependencies; normal CI passed after install-order/delimiter fixes. REUSE T-01/04–06 and T-11 prior conditional coverage. No standalone benchmark or random-branch reruns. See design/phase-9q-evidence.md; actual distributions and barter remain new work.

## Phase 9R test disposition

NEW T-21 funded pro-rata distributions from actual closed operating profit: 10 checks passed. REGRESSION T-07/08/18 due to new verified ledger link and shared operating authority: normal CI passed. REUSE T-01/04–06 and T-10 prior genuine success/failure; final eight genuine failures do not invalidate prior success. No standalone benchmark or random-branch reruns. See design/phase-9r-evidence.md; barter and automatic W review remain new work.

## Phase 9S test disposition

NEW T-21 actual personal whole-title barter, agreed and unresolved/later confirmed basis: 15 new checks passed. REGRESSION T-07/09/15/18 because title history, inventory custody, shared rebate debt and verified ledger links changed: normal CI passed. REUSE T-01/04–06, no standalone benchmark or random-branch rerun. See design/phase-9s-evidence.md; automatic W review remains new work.

## Targeted strict-opening validation (2026-12-14)

Exact validation `588a89c3db47f0bbbd725688e90e816e57a2d862`, run 49387889175 / job 152003800907, disposable PG16. Test-only branch uses existing install sources and backup/digest check, strict fixture retained rather than rolled back. 13 existing genesis + 5 integrated assertions passed; all 9 actual opening reward units delivered, 27 genuine draws, no day advancement, actual ordinary purchase with exact rebate in one commit, stale context and ACL rejected, safe opening report 442 bytes, ordinary purchase full commit 8108 bytes. Dump/restore: all authoritative table digests equal and latest receipt verified. No organization reward occurred in this genuine sample; no reroll. 28/28 runtime/catalog/manifest blobs match main d69e38b135bae90ec95543e66ae289be53f66106. No normal suite rerun, new mechanics or process. Exact test source retained on validation commit; test-only runner not promoted. This closes the persisted-opening and recovery gap, not external deployment acceptance.

## Final simplification review (2026-12-14)

Static review at `3fdda5c05ee5255c3d0bcacfb0faed421ecdbef7`: mandatory bootstrap, current register, candidate runner/manifest, targeted read/monitor, portfolio, world and achievement interfaces, approved economy/progression rules and release metadata. No executable changes or new SQL runs. REUSE T-01/03–18, T-04–06 scale baseline, and verified scope of T-19–23; T-22 persisted opening, actual nine delivered units, ordinary purchase and full disposable restore remain passed in stated scope. No organization reward reroll. Existing aggregate expenses (including payroll), funded distributions, compact portfolio, one module and batched chronological periods are sufficient; do not add individual payroll, distribution schedules, tax/regulatory simulation, administrative steps, or speculative graph/barter/custody features merely for realism. Preserve actual money/title, earned rewards and progression, mandate/reserved decision boundaries, exact time, privacy and integrity. T-21 automatic W review remains a genuine canon-fidelity question: current reconciliation requires a full current-revision supported valuation input, and a later unrelated revision marks the report historical; review how to use supported valuations without routine full-portfolio manual re-entry, no invented prices. T-20 qualitative effects may be narrative when actual effect and consumption are persisted; do not weaken genuine rewards.

Concrete static correction: runtime retrieval route reduced from 21 automatic documents to 2, with design/acceptance and exact historical evidence on demand; GM policy clarifies existing aggregate and compatible-effect approach. No change to runtime, canon, approval, lock or prior test statuses. Candidate monitor already combines nine attributes, condition, cultivation, System stage/credits and accounting boundary status in one derived read. Routine target remains load/commit/verify; payload and wall-time live measurement not established by static inspection. Candidate manifest remains testing-only (placeholder catalog/adapter digests, no owner-approved canon/manifest). Release tag metadata retrieved directly; core/integration/checksum asset digests all match engine-lock, sizes 68812/21133/201 bytes. Connector cannot retrieve binary assets; T-24 byte and in-archive manifest checks still blocked. T-25 separately unauthorized. No live or original campaign access.

## Targeted integrated scenario validation (2026-12-14)

NEW T-23 isolated scenario checkpoints; REUSE prior opening, restoration, scale and component evidence. Exact test-only validation `954e65bc4e0246c94eb45a9822dfbf0b02738ae2`, run 49395889334 / job 152032242298, PG16 disposable socket-only fixture, successful job logs independently retrieved. All 29 production runtime/manifest/catalog/engine-source-lock blobs match current main `b164fb084b409ac4d657c4305aa03061a565c5d4`. Existing component prerequisites through frontier executed as fixture setup, not new acceptance tests; strict genesis, standalone recovery and scale runs deliberately omitted. No executable changes to main; test-only runner and scenarios retained at exact validation SHA.

- Early: actual purchase plus genuine voluntary reward draw in one commit, exact eligible rebate/debt accounting, three actual draws, safe nine-attribute status, no time advancement. Load/commit/verify 1.05/23.84/12.53 ms; load/request/receipt/verify 1043/1616/7827/5940 B; safe status 995 B.
- Middle: already established new synthetic manager mandate (setup outside timed turn), one delegated purchase and correct business/personal cash and rebate, independent outcomes retained, no time advancement, stale writer and private mandate rejected. 0.57/11.69/6.36 ms; 1563/1569/7668/6010 B; safe disclosure 51 B.
- Advanced: actual earned stage >=12 frontier result, no additional AP or time, safe result and independent fresh-connection verification after database commit. 0.88/7.62/5.27 ms; 2927/2078/7868/5734 B; safe result 512 B.

All three scenario assertions passed (10 explicit scenario check groups plus fresh verification; no new failure). Three measured SQL interface invocations per scenario, combined request/response payloads 16426/16810/18607 B respectively. Early/middle isolated subtransactions rolled back deliberately so existing fixture assumptions remain intact; advanced result persisted through final database commit. These are representative checkpoints in a synthetic fixture, not a continuous strict-genesis-to-high-power campaign. Request construction/ID selection and setup were outside timed calls; optional safe projections were tested separately. SQL measurements are not actual trusted connector calls, GM model workload or p50/p95 live timings; these remain E04. T-23 representative scenario scope passed; real cross-chat and narrative/disclosure acceptance still partial. No deployment, gameplay or additional mechanics.

## Next work (ordered)

T-20/21 focused canon-fidelity review: genuine remaining qualitative reward effects and W milestone accounting; implement only demonstrated launch-blocking gaps using existing interfaces and no speculative realism extensions. T-23 representative isolated gameplay and SQL workload checkpoints passed; reuse evidence. T-24 actual pinned archive bytes/internal source pin and exact final manifest/canon; T-25 only separately authorized deployment/live acceptance, including actual connector timing and continuity. No reopening T-01 or T-04–06, no strict opening reroll, no new acceptance gates. 
