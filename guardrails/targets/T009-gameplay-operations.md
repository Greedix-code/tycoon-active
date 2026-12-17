# T009 — Gameplay Operations

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Minimal-input operations that automate complete gameplay objectives.

## Completion criteria

- Design: Specify GM-facing operations, necessary inputs, results and player decision boundaries.
- Implementation acceptance: Demonstrate representative complete gameplay objectives with minimal inputs and no manual effect assembly.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### OP-01 — GM-facing surface

MCP exposes complete gameplay operations, not SQL, arbitrary effect batches or database administration. The following is the initial operation family contract; use typed variants with only relevant fields, meaningful names and accurate tool annotations. Group where this simplifies selection without creating an unbounded catch-all tool.

| Family | Essential GM input beyond bound context | Engine responsibility |
|---|---|---|
| Session/load | Campaign selection if not already bound | Validate binding; return current verified context |
| Inspect | Topic, entity/subject if needed, detail level | Prepare authoritative view, no state changes |
| Advance/activity | Objective, actor/activity or authorized time limit, exceptional circumstances | Schedule, progress, settle due work, interrupt appropriately |
| Commerce | Purchase/sale/transfer/refund, parties or selected offer, terms/purpose | Funds, title, configured System effects, settlement |
| Enterprise | Acquisition/formation, strategy, investment or mandate, required terms | Ownership, accounts, autonomous work and financial settlement |
| Character | Learning, grant use, condition/outcome or other supported objective, necessary facts | Validate applicable rules, calculate and persist changes |
| System | Claim, accept, decline, activate or provide required specification | Eligibility, committed selection, mission/reward delivery |
| World/narrative | Significant new fact, creative outcome or selected directive resolution | Link facts, visibility, consequence processing and continuity |
| Continue/decide | Persisted pending decision ID and actual authorized choice/fact | Resume exact continuation within its scope |
| Operation status | Stable operation reference | Read receipt, current/historical verification and recovery status |

Administrative lifecycle, backup, migration and exceptional recovery are separated from ordinary gameplay tools. Final tool names and typed fields are determined by the approved domain contracts; do not generate one tool per low-level effect. No direct real-world transactions or communication. Creative text may be necessary for a narrative fact; retain it as such, not as executable instructions.

### OP-02 — Bound context and authorization

The engine issues an opaque operation context binding campaign, module version, revision and a stable request identity. The tool interface carries this context automatically where supported, otherwise a compact reference from the last verified result. Each new authorized operation uses a fresh identity; read-only inspection does not consume it. Explicit requests include only the intended action and required game facts; engine resolves known entities, defaults that are actually configured and related mechanical effects. Reject ambiguity affecting authority or outcome. GM interprets actual player intent; engine validates recorded scope, mandates, funds/resources, maximum time and reserved decisions. A tool request cannot itself prove player consent. No inference of consequential personal decisions from a generic instruction to proceed.

### OP-03 — Execution and results

A normal action is one GM-facing call: validate bound context and inputs, execute relevant domain work through one orchestrator, commit atomically, perform fresh independent readback verification (T010) and return status, request reference, current revision, opening/ending clock and location where useful, actual outcome/deltas, next relevant context and any required choice. Do not narrate success on an unverified or unknown result. Return concise typed failures with next legitimate diagnostic action; no raw traceback or secret. A complex action can return a durable continuation at a real decision boundary, not an artificial administrative step. Read-only preview/quote never consumes RNG or authorizes settlement. A lost transport reply is reconciled by operation status and exact identity; platform safety rejections stop the affected request, not an alternate encoding/route.

### Acceptance examples

Single purchase call records payment, configured rebate, title, elapsed activity/time and verified receipt; one enterprise objective performs required internal setup; advance stops at actual player decision and resumes correctly; new scene load and ordinary follow-up without repeated manual retrieval; retry and stale context safely distinguished. Target 1–2 GM-facing calls per routine objective, zero manual arithmetic/SQL; measure actual connector behavior rather than guarantee latency or platform approval.

### Integrated contract — request and result

Use a small typed tool family as specified in OP-01. Session/load and successful mutation return a compact operation context with campaign, context generation, revision and a fresh stable next-request ID (opaque token may carry these fields). The caller has the request identity before dispatch, so a lost reply can be inspected using that same ID. Inspect/status reads do not consume the next-request ID or authorize actions. For an accepted request, the same context and exact typed payload replay the same receipt; a different payload under an already accepted ID conflicts. Concurrent attempts from the same revision cannot both mutate. On a legitimate rejected precondition, return current context and explicit corrective information; do not silently rebase or retry. Host-side safety rejection is not an engine failure to work around.

Every mutation includes a typed objective/variant, required subject/terms, actual authority reference (player intent or mandate), and explicit time bound when time may advance. Engine resolves previously persisted references; it does not invent missing terms. A pending response is resumed by a fresh request ID bound to the pending ID and its recorded scope, not by modifying the prior committed request. One blocking requirement per active advancement chain; other optional offers and grants may coexist. A continuation cannot perform unrelated or newly unauthorized actions.

Result envelope: status (verified, blocked/needs_input, rejected, unverified/unknown or historical as appropriate), stable request ID, campaign/generation/revision, actual committed outcome, opening/ending time and relevant location, completed vs outstanding intent, required decision reference/options if any, compact context and next-request context when safe. A partially completed action is labeled as such, not a failed entire action. Read-only preview has no settlement/consent semantics. Default target one call for known objective, second only for material information or actual decision. No tool for raw SQL, arbitrary low-level effect list, arbitrary code or direct state overwrite.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Initial trusted internal GM objective service. Load issues a compact campaign/module/generation/revision/request reference; typed advance, continuation, fictional purchase/transfer/refund, scene/fact and manifestation operations invoke existing atomic settlement and independent verification, then compose the fresh scene/outcome envelope in the same outward call. Exact major-unit decimal text converts automatically to minor units. Read-only status distinguishes unknown, absent, unverified, current and historical requests; rejected terms and conflicts do not silently retry or rebase. Initial objective tests PASS 4/4; full suite 102/102 (deb94360e2ff720b7c74d436aff76cf0e5588ec0, Actions run 49950695305). The reference is not an authenticated token or evidence of player consent. MCP transport, remaining objective families, composite commerce/time and enterprise setup, stronger error classification, operation limits and actual authority validation remain outstanding. No deployment or production connection changed.

2026-12-16 — Extended the internal objective service to cover existing enterprise acquisitions and strategy changes, configured character effects, breakthrough/mission decisions, reward activation/specification, reactive developments, narrative threads and targeted read-only inspection. Existing domain validation and source identities remain authoritative; equity purchase currency is resolved from the enterprise account. Breakthrough and reactive development outcomes are included in the verified envelope. Additional objective tests PASS 3/3; full suite 105/105 (4fa4d9c7679ed66a4a8d93f0412a317e395e7a93, Actions run 49951014027). These are typed internal adapters, not new domain mechanics. Composite purchases/time, enterprise formation, activity scheduling, real authority checks and MCP transport remain outstanding; configured direct effects are trusted GM inputs only, not independently authorized player actions.

2026-12-16 — Added atomic purchase-and-advance objective. Purchase and its automatic benefit settle at opening tick, then the explicitly authorized interval processes ordinary time, activity and world rules. Enterprise planning uses the post-purchase projected balances; verification reconciles intermediate purchase balances against independently verified later enterprise postings. An opening decision blocks the purchase; a later decision preserves the completed purchase and only the original time continuation. No additional purchase on continuation or replay. Composite tests PASS 4/4; full suite 109/109 (e23dad182a09c9a47736749c3ec5873c74ef2807, Actions run 49951681193). Enterprise formation and runtime activity scheduling remain outstanding, alongside MCP integration and authentic authority. This slice covers purchase plus elapsed time, not arbitrary multi-action bundles.

2026-12-16 — Added runtime scheduling of campaign-configured activity templates and explicit appointments. The engine derives rate, exclusive actor reservation, completion effect and continuous method from pinned configuration, validates duration and overlapping reservations, and establishes the schedule without advancing time. Stable request-linked identities and fresh readback validate schedule and mechanical binding; ordinary advancement executes it. Scheduling tests PASS 3/3; full suite 112/112 (dd4cb953c46e98a205342023c27846ac369e365d, Actions run 49952004799). Appointment labels are carried in stable IDs; cross-type appointment/activity resource arbitration and rescheduling/cancellation remain limitations. Enterprise formation, authenticated authority and MCP integration remain outstanding.

2026-12-16 — Added single-founder enterprise formation with a new separate cash account, funded initial capital, direct equity, explicit management mandate and aggregate rates. Reuses established enterprise cadence or initializes it from pinned interval configuration; no valuation is invented. Formation, capitalization and ownership settle in one transaction and receive independent readback. Formation tests PASS 3/3; full suite 115/115 (a4d1e4fbd24e6d8430dcec55ee10df3e16407db7, Actions run 49952435657). Multi-founder formation, nested holdings, authority enforcement and transport remain outside this slice.

2026-12-16 — Added isolated MCP adapter using the pinned official Python SDK version already selected for the connection smoke test. Ten tools: three read-only and seven typed objective families with strict variant schemas, explicit authority reference, stable bound context and fixed method mapping. No generic SQL, administrative tools, arbitrary actions or network listener. Tests exercise actual SDK client calls against disposable PostgreSQL; schema rejection, replay, decision and continuation are included. Initial protocol run FAILED (9a188be5157ee82238c8602667f1d3dad487525b, Actions run 49953148137): 116/118 tests passed; two client tests attempted to index absent structuredContent at load. The test client now checks MCP error status and accepts either structured object data or a single JSON text block, preserving all gameplay assertions. Corrected protocol tests PASS 3/3; full suite 118/118 (b2c778e1e12f2210563c64f8adf3f91a9c3e8ffc, Actions run 49953616645); no production adapter behavior or gameplay mechanics changed. This is not authenticated deployment; T010 must establish principal binding, authority and recovery before production transport activation.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. Principal-bound MCP cross-domain operation and replay denial passed. No production readiness or exhaustive domain coverage claimed.
