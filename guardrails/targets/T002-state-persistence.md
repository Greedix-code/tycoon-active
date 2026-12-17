# T002 — State and Persistence

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Reliable, organized storage and retrieval of campaign information.

## Completion criteria

- Design: Specify authoritative data ownership, state model and retrieval contracts.
- Implementation acceptance: Persist and retrieve representative state accurately across sessions without conflicting authoritative copies.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

### S-01 — Authoritative information ownership (approved 2026-12-16)

Use two authoritative sources with distinct responsibilities:

- Versioned campaign package in Git: fixed setting definitions, mechanical rules, initial data and narrative reference material. Pin the approved package version for each campaign. Initial data is a template, not a live copy of current facts.
- PostgreSQL: all evolving campaign facts, including time, characters, finances, possessions, relationships, events, decisions, current world conditions and narrative continuity. Use the engine as the sole routine gameplay read/write interface.

A changing fact has one authoritative home. A character's initial biography may be part of the campaign package, but subsequent developments belong to live state. Current projections can combine static and evolving facts without maintaining competing editable copies. Chat transcripts, generated summaries, temporary caches and backup archives are not authoritative state. Store concise consequential narrative facts, not mandatory full transcripts.

The engine loads the correct pinned package and associated campaign state, checks their binding, and prepares the combined view. The GM does not reconcile sources manually. A mismatch or unavailable authority prevents state-changing operations until resolved. No separate narrative database or synchronization service by default.

Rationale: preserve reliable continuity with minimal retrieval and reconciliation overhead. Physical schema and retrieval contracts remain open within T002; context selection details belong to T008 and recovery to T010.

### S-02 — State organization (approved 2026-12-16)

Organize PostgreSQL state by actual Tycoon domains: campaign identity and clock; characters and progression; economy and ownership; System grants and objectives; world, relationships and conflict; activities and schedules; narrative continuity. Each domain owns its authoritative mutable facts. Use ordinary relational tables and stable identifiers for shared identities, relationships, ownership, exact numerical values and frequently queried fields. Use validated structured JSON only where campaign-specific data genuinely varies, and concise text for personalities, motives, knowledge and significant narrative developments.

Maintain directly readable current state plus a compact history of committed operations and consequential changes. Do not require replay of the entire campaign history to obtain current state. State updates and their operation records settle atomically; retain sufficient identity and revision information for verification and recovery, with detailed integrity contracts assigned to T010. Derive totals and views from authoritative records; any stored projection must be mechanically maintained, not separately editable. Persist meaningful developments rather than every incidental action or administrative substep.

Use independently bound campaign state, with a separate database per campaign as the default isolation arrangement; no shared mutable cross-campaign world. The GM never needs to know table names or join records. The engine resolves stable identifiers and prepares domain views. Exact tables, fields and indexes follow the respective domain designs and integrated review; do not prebuild a universal entity-attribute-value schema, separate document store or event-sourcing framework.

Rationale: straightforward relational organization supports integrity, compact retrieval and maintainability without simulating unnecessary detail.

### S-03 — Information retrieval (approved 2026-12-16)

The engine provides purpose-oriented retrieval rather than database-oriented queries. A session starts with the bound campaign's verified identity, module version, current revision, clock and relevant scene state. Ordinary operation results include the updated relevant context, so the GM does not reload unchanged information or make a separate status call by default. Additional queries request a gameplay subject and, when necessary, a particular entity or detail level (for example: character, finances, possessions, schedule or current location). The engine resolves references, joins domain records, calculates derived values and retrieves relevant pinned campaign definitions internally.

Return compact, consistent views with the applicable campaign identity and revision. Use a consistent database snapshot for related facts; distinguish missing, ambiguous, restricted and truncated information from confirmed absence. Never silently choose between materially ambiguous identities. Allow detail expansion or bounded continuation when needed, without loading entire histories or unrelated domains. Retain exact values internally and provide appropriate readable representations. Reuse unchanged pinned definitions and avoid stale mutable state; state-changing operations independently check the applicable revision and authority.

The GM should request the information needed for a decision, not specify tables, fields, joins or storage paths. T008 defines scene relevance, narrative visibility and continuity selection; T009 defines the final GM-facing operation surface; T010 defines detailed integrity and recovery behavior. No separate search service, vector database or caching infrastructure unless a concrete requirement justifies it.

Rationale: one useful answer per retrieval objective, with the engine responsible for assembling and interpreting mechanical facts.

### Integrated contract — logical persistence and identity

Minimum logical records (physical names are implementation details): campaign binding (campaign UUID, engine/package/schema versions and digest, lifecycle, context generation, revision, tick); operation (request ID, canonical payload/hash, base/result revision, receipt, verification state); pending requirement (ID, source operation, kind, scope, blocking flag, remaining intent, status); random stream/draw receipts; mandate; actor/entity and location identities; domain-owned records defined by T003–T008. State-changing operations carry campaign identity, generation and expected revision; generation changes on lifecycle/version adoption or recovery even when game time does not. Stable UUIDs identify runtime entities; static definition IDs are namespaced by the pinned package. Source-linked child effects use a deterministic identity derived from their parent source, rule and occurrence, not fresh IDs on replay.

Use foreign keys, unique source identities, checks for valid enum/state transitions and exact PostgreSQL numeric types as appropriate. A single campaign database remains the default. Shared references use stable identities; do not repeat editable owner, balance, progression or calendar facts in other domains. Current scene location is an actor/location fact referenced by context, not a second copy. Operation history is sufficient for replay, verification and audit, not full event sourcing. Store precise numbers as integer or decimal strings at JSON boundaries where precision could be lost; internally use exact integer/decimal/rational arithmetic with configured rounding. Reject out-of-range technical values explicitly, never silently cap game progression.

Retrieval uses read-only consistent snapshots. Return campaign, generation and revision with bounded views; mandatory unresolved requirements and material omissions explicitly flagged. Reads do not issue random draws or progress fictional time.

## Completed work and evidence

Target approved 2026-12-16. Design opened after T001 design review; S-01 through S-03 approved. Design review: authority, logical domain ownership and retrieval contract cover T002 criteria. Physical schema details follow domain design and integrated review. No implementation or executable validation completed.

2026-12-16 — Initial PostgreSQL binding, empty-template initialization, consistent bounded reads, source-linked synthetic narrative facts, operation receipts, durable verification gate and replay implemented. Real PostgreSQL foundation tests PASS: 9/9; total suite 20/20 with no skips (commit c645b39372e554fe59b28c1ffb604840b619eaa5, Actions run 49919156978). Verified state persisted across independent connections, replay, rollback, concurrent request protection, isolation, bounded reads and durable verification recovery. No runtime tool, full domain state or production access.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. Data-only nonempty campaign initialization and rejection/rollback of invalid configurations passed. No production readiness or exhaustive domain coverage claimed.
