# Tycoon III — current launch-readiness record

**Status:** implementation in progress; no integrated runtime validation, deployment, installation, or gameplay authorized.  
**Last verified source:** `bf4206972a9d357f38f62146555e907cb7c1fd89` (2026-12-18).  
**Latest isolated development CI:** [run 50322951915](https://github.com/Greedix-code/tycoon-active/actions/runs/50322951915), 196/196 passed, PostgreSQL 16 disposable test service. This is **not** integrated runtime acceptance.

This is the **one current human-readable development and launch-status record**. The [implementation register](implementation-register.md) retains acceptance criteria; [implementation evidence](implementation-evidence.md) is historical test evidence; [launch readiness review](launch-readiness-review.md) records the approved bounded scope and authorization gates. The [package README](package/README.md) describes the restricted development package. `workspace-status.json` is the machine-readable lifecycle snapshot. Do not maintain a second running progress diary.

## Six implementation batches

| Batch | Development status | Evidence and actual remaining work |
|---|---|---|
| 1. Dynamic registration (E1) | **Development-verified** | Sparse definitions, acquired methods, actors, agendas, tensions, retirement, zero-balance accounts/assets, scene and resource registration use existing services. Earlier isolated CI 50214034689 passed. |
| 2. Effects and entitlements (E2) | **Development-verified** | Typed numeric/character, currency, physical-title, knowledge/service/access/capability and immutable pending award delivery verified. Isolated CI 50221865278 passed. |
| 3. Cultivation (E3) | **Development-verified** | Dynamic methods, exact guided/independent rates and resource costs, minor stages, major-realm consent, resource conversion, reserve recovery, foundation integration/refinement and independent crossing XP. Latest isolated CI 50309322370 passed 192/192, including dedicated cultivation and replay tests. |
| 4. Economic obligations and eligibility (E4) | **Partial — recurring contracts development-verified** | One GM-operable obligation mechanism now settles recurring wages, rent and contracts at exact fictional boundaries; tracks arrears, supports prorated termination and GM inspection. CI 50322951915 passed, including post-termination arrears settlement and safe same-tick termination. Remaining E4: beneficial interests, mixed consideration, qualifying transfers/FX fees and opening contract bindings. Frozen pending-purchase correction and net-refund settlement remain verified. |
| 5. Objective recognition (E5) | **Incomplete** | General evidence-linked contextual/qualitative achievements and major-event recognition with exactly-once delivery. Existing skill ranks, cultivation crossings, accepted offers and chronological earned XP already function; avoid a new recognition subsystem. |
| 6. Campaign integration and launch preparation | **Incomplete** | Pin opening bindings/standing commitments; reconcile schema, restricted grants and host GM interface; verify access, snapshots and recovery, all 19 functions, and representative gameplay flow. No infrastructure or live state touched. |

**Original nine-target register:** 0/9 closed; those targets require broader integrated acceptance than individual development batches. **Development batches E1–E3:** verified in isolated CI; **E4–E5 and launch preparation:** open. Neither test count nor a batch's development verification authorizes runtime validation or launch.

## Checklist resolutions verified during comprehensive review

| ID | Disposition | Basis |
|---|---|---|
| S17 — GM/software separation | **Existing** | `guardrails/decisions.md` F-003 and the gameplay interface delineate judgment from deterministic computation. Real interface usability remains S05/S10. |
| S31 — Gameplay acceptance criteria | **Existing** | `campaign/implementation-register.md` defines gameplay objectives and acceptance gates, not component-count targets. |
| S32 — Development workflow | **Consolidated into S13** | Approved six-batch execution protocol governs implementation. Actual elimination of fragmented execution remains S13. |
| S33 — Speculative functionality | **Existing** | Bounded E1–E5 scope and stop rule in `campaign/launch-readiness-review.md`; this is an enforced scope decision, not proof that all engineering is complete. |
| S01 — Economic obligations | **Completed (mechanism; isolated development)** | Recurring wages, rent and contracts, exact boundaries, partial-period accrual, retained arrears with later settlement even after termination, same-tick payments, persistence, replay and GM inspection passed CI 50322951915. Actual initial bindings remain S06. |
| S18 — Economic contracts consolidation | **Completed (isolated development)** | One shared obligation type for contractual wages, rent and recurring payments reuses the clock and cash ledger, avoiding separate payroll and rental subsystems. |
| S03 — Pending spending classification | **Completed (isolated development)** | Previously pending purchases may be resolved with GM attestation, preserving original frozen rate; partial prior refunds, later refunds, replay and rejection have passing bound-commerce regression in CI 50318319533. Complex beneficial interests remain S02. |
| S12 — Outdated progress records | **Completed (current records)** | Reconciled the current status, package summary and machine lifecycle snapshot to verified 2026-12-18 evidence; older evidence and decisions marked historical. |
| S30 — Development documentation | **Completed (consolidation)** | One current human-readable status record, with historical evidence, acceptance criteria and package instructions separately identified; no parallel active progress diary. |
| O15 — Launch-readiness documentation | **Completed** | This record is the single maintained human-readable launch-readiness source. |
| O20 — Finite launch stop condition | **Existing** | Approved readiness review explicitly stops engineering once necessary launch objectives are fulfilled. |

**Checklist accounting:** 11/56 resolved (4 existing, 6 completed, 1 consolidated), 45 unresolved. Remaining checklist items retain their original priorities; none are silently waived.

## Remaining critical path and separate authorization gates

1. Complete and verify E4 and E5 using existing authorized operations and source-linked mechanical receipts.
2. Bind the exact approved opening commitments and establish a usable GM operation path for the 19 initial System functions, including contextual judgment where appropriate.
3. Prepare the restricted installation, trusted host/principal, schema/grants and a campaign-specific recovery acceptance case. Keep existing campaigns and retained infrastructure untouched.
4. **Request separate authorization** before integrated runtime validation; verify an isolated full gameplay flow including interruption/replay, hidden-information separation and recovery.
5. **Request separate authorization** before deployment/initialization and again before starting gameplay.

Do not treat a development-only package, simulated acceptance, or the isolated test adapter as a production runtime. Preserve campaign discovery; never disclose GM-only design content in ordinary review or player-facing summaries.
