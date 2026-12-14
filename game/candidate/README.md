# Phase 9C production-oriented runtime candidate (testing only)
This is the current integrated candidate, not a live pack. Same pinned upstream core and ledger, one registered module/combined verifier, guarded to testing lifecycle. No installation on a live/previously used campaign. Phase 9B reference/fixture remains under game/runtime/.

## Install/test routing
Use game/candidate/run-smoke.sh with exact upstream sources and local disposable PostgreSQL 16/17. Script verifies five pinned Git blob hashes; no campaign credentials, only a new socket-only local test DB. Install order: upstream core/ledger, install.sql (authority/finance), install-system.sql (catalog/daily/RNG), install-period.sql (operating reserves/close), install-progression.sql (training/mastery/AP/evolution), install-reward.sql (adapter/delivery/activation). Candidate manifest placeholders pool_digest and adapter_digest must be calculated by rpg.digest over installed JSONB; synthetic test overrides calendar/base attributes. Not an owner-approved production manifest. No actual genesis.

## Verified scope
Run 49330283820 validated identical candidate code at 7e91e9857edc434678d28838a8650f0663309a7c: 71 explicit checks, actual genuine draws/delivery, payment/refund/mandates, funded segments/linked refunds/month close, natural progression and mastery/evolution, consent/effects, independent verification, concurrent identical retry and local pg_dump/pg_restore table digests/ACL. See design/phase-9c-evidence.md for precise provenance and limits. Do not claim qualitative reward semantics or entire production acceptance from counts.

## Open
Complete actual lawful genesis, financial ownership/control lifecycle and amendments/FX/consolidation, full cultivation and effect consumers, additional achievements/missions/autonomous events, qualitative delivery/comprehension, targeted private/player projections and production-scale/compact transport. Do not promote testing mode. Archive bytes, external backup and actual connector gates remain separate. Keep approved foundations closed.
