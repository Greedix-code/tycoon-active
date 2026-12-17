# T003 — Time and Activity

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Automated fictional time, scheduling, concurrent activities and periodic processing.

## Completion criteria

- Design: Specify time authorization, activity overlap, due work, periodic processing and interruption rules.
- Implementation acceptance: Demonstrate authorized time advancement, concurrent activities and correct due processing without skipped or duplicate work.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### TM-01 — Clock and authority

One monotonic fictional clock per campaign, represented as integer ticks; default resolution one minute, calendar and local presentation supplied by the campaign. Real time never changes fictional time. Ordinary interactions may take zero ticks. Every progression request has a player-authorized objective and maximum ending tick, or a recorded standing mandate. The engine derives actual duration from configured activity terms and circumstances supplied by the GM, stops within the bound and reports any remaining interval. No arbitrary turn duration or compulsory daily routine.

### TM-02 — Activity and schedule

Store appointments (identity, start/end, location, status, participants), activities (actor, type, interval, rate/input facts, resource allocation, progress, state), delegated projects (objective, owner, mandate, milestones, completion conditions) and recurring period cursors. Campaign config defines activity compatibility and resource constraints. Allow passive and independent activities to overlap; reject double allocation of the same exclusive actor/resource or duplicated progress. Activities progress from their last settled tick, not the number of GM messages. Engine resolves predictable routine work and presents only material exceptions. Optional schedules can be rescheduled; required commitments or unresolved consequential events may interrupt advancement.

### TM-03 — Boundary processing

Advance to the earliest of requested end, due appointment/task, activity completion or relevant scheduled system/world/period boundary. Process elapsed activity contributions once, then due effects at that tick using a fixed documented priority: activity completion and scheduled settlements, recurring economic close, System cadence and milestones, world/director checks, followed by any derived effects in dependency order. Campaign-specific prerequisites can impose earlier ordering; reject circular dependencies. Stable IDs break ties. Re-evaluate newly due work until resolved; guard against infinite same-tick cascades and stop with a durable continuation rather than skip work. Domain subsystems report next due boundary and deterministic outcomes to the orchestrator; they do not advance the clock independently.

If a material player decision or creative GM fact is needed, settle completed lawful progress up to that boundary, persist the unresolved requirement and return the decision; do not pass it or invent the result. Next operation continues from the recorded cursor. A single ordinary advance may handle many days or enterprises internally. Batch recurring homogeneous work when equivalent to chronological processing; do not simulate minutes or idle NPCs individually. Period IDs and activity cursors prevent duplicate accrual. A period with unresolved mandatory settlement is not marked closed. Exact transaction/recovery semantics: T010.

### Acceptance examples

Verify zero-time administrative/read actions; daily/monthly boundary crossing; two compatible concurrent activities and an incompatible overlap; a time skip interrupted by a reserved decision; retry of a period close with no duplicate outcome; identical results for equivalent segmented and combined time advances where no intervening choices exist.

### Integrated contract — chronological execution

The coordinator alone changes time. At each boundary, settle accrual over the half-open interval [previous_tick, boundary_tick), using rates and ownership effective during that interval. Apply due changes at the boundary before beginning the next interval. Include progression thresholds, resource exhaustion, modifier expiry, mandate limits and ownership/rate changes as boundaries when they affect outcomes. Due work at the current tick is processed before advancing. Stable occurrence identity is (definition/source, scheduled tick or period, occurrence index); segmented advances must preserve accrual remainders and draw ordering so equivalent authorized intervals settle equivalently. Calendar-derived period boundaries are computed from the pinned calendar, not wall time.

The priority in TM-03 governs independent same-tick work. Mandatory immediate consequences (including purchase-linked benefits) are part of their originating domain transaction, not deferred to the daily System pass. Each completed phase emits typed source facts; process dependent mandatory consequences before the next interval. When a new same-tick prerequisite appears, resolve it in the current drain without repeating settled occurrence IDs. A bounded drain that cannot finish returns an explicit blocked continuation; never silently skip due work.

Each complete GM call commits one coherent authorized segment. If a blocking requirement occurs before an intended action's scheduled settlement, do not settle that action early; preserve remaining intent. If it occurs after settlement, report the completed part and resume only outstanding work. Appointments have explicit upcoming, started, completed or cancelled state; next appointment excludes started/completed/cancelled items. Nonblocking offers, voluntary activations and background narrative leads may remain open without freezing time. A blocking creative fact or player choice prevents crossing only its actual boundary.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Deterministic time-domain planner implemented: bounded integer-tick advancement, exact fractional activity accrual, resource compatibility, stable due occurrences, fixed and Gregorian daily/monthly period cursors, required appointment interruptions, optional schedule behavior and resumable processing limits. Planner tests PASS 12/12; full suite 32/32, no skips (commit c70e7a5c1be2aace7a880a44c2ec083c8db757f0, Actions run 49920178630).

2026-12-16 — Initial relational time state, shared coordinator integration, exact progress persistence, source occurrence uniqueness, persisted appointment continuation, synthetic period receipts and independent verification added. Integration tests PASS 5/5; full suite 37/37, no skips (commit 7315f343a69959bf09ae4650ea555f8397b20ff4, Actions run 49921476221). Verified persistent concurrent progress, appointment continuation, retry, no-op revision, interrupted verification, discrepancy detection and rollback. No production authorization or real economic/System/world period effects yet; non-synthetic period mode fails closed. Administrative fixture schedule creation only. No-op receipts do not increment gameplay revision.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. Explicit enterprise and world period dispatch in a newly initialized module passed without synthetic mode. No production readiness or exhaustive domain coverage claimed.
