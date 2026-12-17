# T008 — Context and Continuity

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Automatically prepare relevant information and preserve narrative continuity.

## Completion criteria

- Design: Specify context selection, structured mechanics, narrative records and continuity.
- Implementation acceptance: Demonstrate compact, accurate scene context and continuity across sessions without manual reconstruction.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### CT-01 — Scene context

Build context from the authoritative campaign package and a consistent state snapshot. Default scene envelope: campaign and revision, fictional date/time/location, current activity, next relevant commitment, present parties, immediate decisions/constraints, new System or world directives, changed mechanical facts and concise open narrative threads relevant to the scene. Do not return the entire character sheet, portfolio or lore by default. Full status and domain detail remain available on request through T002. The engine can calculate date display, next appointment and financial/progression deltas; GM does not reconstruct them.

Selection begins with current scene participants, location, intended objective, direct relationships, due obligations and changed facts. Expand only along relevant links and explicit topic requests; order by decision urgency and relevance. Always include facts that could materially change authorization or outcomes, even if the ordinary output budget is reached. Mark omissions/truncation and provide a bounded continuation. Use deterministic IDs, tags and relational lookup first; no separate vector database or background summarizer by default. If relevant facts cannot be selected reliably, return a focused clarification rather than fabricate relevance.

### CT-02 — Narrative continuity and visibility

Persist concise consequential narrative records: factual development, affected entities/location, fictional time, source operation, visibility/knowledge scope, open/closed thread status and any future obligations. Store character personality and motivation in brief meaningful prose. Distinguish objective world facts, actor knowledge/beliefs and player-visible facts. A narrative summary is not an editable duplicate of balances, progression or other mechanical state; reference the authoritative record. The GM supplies significant creative facts as part of the operation that establishes them, or through an authorized narrative update when no mechanical action occurs. No full transcript requirement.

Load a fresh verified scene context on session start. Following an operation, return a compact change summary and any required next context from the committed state, eliminating routine reloads. Carry a short current-scene anchor and unresolved thread references in state, not a second manually maintained handoff. Private GM information and player-facing projections are separate output sections; never expose private random seeds, unseen facts or hidden outcomes in the player view. Tool access controls enforce appropriate principals; GM is still responsible for what is narrated.

### Acceptance examples

Resume a fresh session with no reliance on chat history; retrieve a relevant actor's personality, knowledge and actual current capabilities; changed schedule appears without a separate reload; unresolved directive and player decision survive restart; private information excluded from player projection; material facts retained under compact output limits. Measure representative payload sizes, relevance accuracy and call count during validation.

### Integrated contract — result envelope and continuity

The context builder receives the fresh verified snapshot and operation outcome, not arbitrary stale chat memory. Its core envelope includes campaign/generation/revision, opening/ending tick and readable date/time, actual current location, current/next scheduled commitment, meaningful deltas, required decisions, visible events and relevant open threads. Provide GM-only facts separately from player-safe facts; player projection is a deliberate field/record visibility filter, including nested values and inferred disclosures. No raw private receipts in player output. When a fact is important for an imminent decision, include it or explicitly flag the missing information and block that decision; do not silently truncate it. When no future appointment exists today, say so; the next scheduled appointment excludes an appointment already entered. Long lists return totals and stable detail references.

Narrative facts have stable source-linked IDs and provenance; corrected facts are explicit later updates, not silent replacements. Store current scene anchor and open thread references in authoritative state, with visibility and affected entity links. Use ordinary deterministic retrieval and concise narrative descriptions; no background LLM agent, additional model calls or vector infrastructure required. GM supplies new significant narrative content where creative judgment is indispensable. Read-only context refresh remains available without advancing time.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Initial scene context uses one verified repeatable-read snapshot, durable scene anchor and source-linked narrative threads, relevance by location/participants, bounded recent facts and scheduled activity/appointment summaries. GM view contains relevant actor profiles/beliefs, pending rewards and directives; immediate world obligations bypass ordinary output limits. Player projection omits private objectives, beliefs, profiles, pending reward constraints and unmanifested directives. Initial scene tests PASS 4/4; full suite 95/95 (ac36a00507d04c57c5cf6731889f244c7159cb1d, Actions run 49949579139). General actor capability detail, broader fact tagging, precise per-operation deltas, topic retrieval, mandatory decision completeness beyond world blockers and unified post-operation context remain open. Authenticated principal enforcement remains T010; visibility selector alone is not access control.

2026-12-16 — Added internal verified-operation context composition: bounded actual settlement and posting changes, progression application counts and rank changes, reward/milestone summaries, opening/ending time and current scene in one repeatable-read snapshot. Historical outcomes remain explicitly historical and are not mixed with current state. Explicit detail retrieval supports actor profiles, stored beliefs, actual character capabilities, narrative threads and paginated pinned topics. Private actor/topic detail is GM-only; player thread lookup filters visibility. Operation context/detail tests PASS 3/3; full suite 98/98 (2c70392f5603a505964a8dad7524c65e1e498fbd, Actions run 49950084077). Ordinary mutations still return their original receipts until the T009 adapter composes this envelope; numeric character deltas are not yet recorded separately, and broader fact tagging, full decision completeness and principal authorization remain open.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. Principal-bound MCP cross-domain operation and replay denial passed. No production readiness or exhaustive domain coverage claimed.
