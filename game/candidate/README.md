# Phase 9D production-oriented runtime candidate (testing only)
Current integrated candidate, not a live pack. One registered campaign module and combined verifier with pinned upstream core/ledger. Testing lifecycle only; no actual campaign genesis or installation on live/previously used campaign. Phase 9B reference remains game/runtime/.

## Install/test
Use game/candidate/run-smoke.sh with exact upstream sources and local disposable PostgreSQL 16/17. Five pinned Git blob hashes verified, no campaign credentials, socket-only local DB. Install core/ledger, install.sql, install-system.sql, install-period.sql, install-progression.sql, install-reward.sql, install-cultivation.sql, install-read.sql. Candidate manifest pool_digest/adapter_digest computed over installed JSONB; fixture overrides calendar/base attributes. Testing-only, no owner-approved manifest.

## Verified
See design/phase-9c-evidence.md and design/phase-9d-evidence.md. Run 49333113849: 105 explicit checks and fresh-connection verification, concurrent identical retry, actual disposable dump/restore. Existing financial/period/System/progression/reward slices retained. Added immutable cultivation/method/Qi/foundation/work-effect operations and context-bound trusted GM and scalar player reads. Actual method knowledge/preparation requires trusted GM evidence; unready risky major attempts rejected pending explicit adapter. Counts do not establish all semantic reward capabilities or production-scale acceptance.

## Open
See design/phase-9d-evidence.md. Remaining mission/achievement/evolution/autonomous execution, qualitative rewards and capabilities, risky breakthrough, lawful genesis, full ownership/control/reserves/FX/consolidation, complete safe projections and production-scale/scenario/security validation. Archive bytes and final production manifest not verified. No promotion of testing mode, no engine retest absent deficiency; live deployment and external backup/connector gates separate.
