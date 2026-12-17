# T007 — World and Conflict

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Independent world activity, NPC behavior, relationships and conflict escalation.

## Completion criteria

- Design: Specify independent world activity and the Conflict and Escalation Director, including GM judgment boundaries.
- Implementation acceptance: Demonstrate independent activity and context-appropriate conflict/escalation without artificial scaling or compulsory adversity.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### WC-01 — Independent world activity

The campaign provides locations, factions, relevant actors, market/world standards, agendas and event profiles. Runtime owns changes: actor commitments, relationships, knowledge, active agendas, significant world conditions, scheduled events and unresolved opportunities. Only model actors, institutions and facts that have actual or foreseeable gameplay consequences. Ordinary background activity uses aggregate rules and periodic checks, not individual full-time NPC simulations. Relevant actors progress their agendas according to available resources, knowledge and opportunities independently of protagonist actions. GM supplies motives, creative developments and actual consequences; engine handles timing, eligibility, weighted selection and mechanical state updates. World events may be neutral, beneficial or adverse, and may remain unknown to the protagonist.

### WC-02 — Conflict and Escalation Director

The director is a native engine subsystem, not a GM suggestion to add drama. Maintain a small record per material tension: parties, competing interests, source, grievance/relationship facts, actor knowledge, relevant constraints, present intensity/stage, last change, next eligible check and unresolved decision. Campaign defines categories, personality/interest factors, triggers, probability weights, escalation stages and de-escalation conditions. Use explicit scheduled, reactive and opportunity-driven checks. Evaluate independently motivated actors using what they know and can actually do; never use protagonist wealth/power as a balancing target. A capable actor may rationally withdraw; an arrogant or misinformed actor may initiate disproportionate conflict. Existing tension can intensify, persist, cool or end according to circumstances. A check can yield no change, peace, opportunity, emerging conflict or escalation. No mandatory conflict quota, artificial comeback, scripted adversity or automatic preference for peaceful outcomes.

For each eligible check, construct only justified candidate developments from persistent facts and applicable campaign rules; resolve thresholds and, where configured, sample among candidates with the persistent random stream. Save the source, resulting directive, intensity, participants and knowledge boundaries once. Reassess only at configured cadence or a material change, not every message. If the selected development requires GM creation or player action, return a durable narrative requirement with the minimum necessary facts; the GM determines the specific scene, dialogue and creative consequences within that directive. The director does not choose the protagonist's response or settle combat. Escalation already selected cannot be silently replaced simply because the GM prefers a quieter scene. Material new facts may justify a recorded later change.

### WC-03 — Relationships and knowledge

Keep relationship facts (parties, type, significant trust/grievance changes, relevant history), reputation/influence scope, knowledge provenance and relevant disclosure boundaries. Numeric scores only where a campaign uses them; concise prose for personality, motives and relationship meaning. Record actual information transfer and actor beliefs separately from objective world truth. Social choices, agreements and conflict outcomes belong to the GM/player; mechanical consequences follow established domain rules. When consequences require player decisions, T003 stops at the boundary.

### Acceptance examples

Actor agenda advances during a time skip without protagonist input; an independent opportunity emerges; justified rival escalation and rational withdrawal; a misinformed rival initiates a conflict without protagonist-relative scaling; repeated identical operation cannot reroll a directive; no conflict manufactured when no justified candidate exists; actor cannot act on undisclosed knowledge. Test engine directives separately from GM narrative resolution.

### Integrated contract — director output and authority

Store each check's stable trigger/occurrence identity, applicable configuration version, relevant actor knowledge/interest facts, eligible outcomes, selected directive and status. The director uses the shared RNG service (T006) when randomness is configured. Domain output is a compact directive: ID, participants, intent/category, intensity, timing/location if established, relevant knowledge and constraints, visibility, required GM fact or player decision, and blocking status. The engine may apply fully defined mechanical background changes; a selected creative development remains a persistent directive until the GM establishes its manifestation. No forced protagonist choice, automatic resolution or tactical scripting. Differentiate background/informational developments from immediate obligations; only the latter block time when proceeding would contradict actual agency or world facts. Resolving a directive records the GM's actual narrative fact and validated mechanical consequences; new material circumstances may change it through a subsequent auditable action. A repeated check does not redraw or silently erase the selected result.

Keep actor knowledge, objective truth and player visibility distinct. Candidate generation only uses relevant actors, actual motives, opportunities and campaign calibration; no mandatory drama frequency or protagonist-relative balancing. A campaign may specify a baseline check cadence but not force an unjustified outcome.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Initial independent world period handler: sparse actor agendas, capped aggregate progress and completion opportunities, actor-specific beliefs with provenance, persistent tensions, campaign-defined eligible developments, separate world RNG stream, no justified candidate/no draw, durable pending directives and GM manifestation, and visibility-filtered views. World checks depend on pinned profiles and actual stored actor beliefs/grievances, never protagonist wealth or stats. Initial world tests PASS 3/3; full suite 85/85 (a9a1cf5e6c8f65b407b9aa79dd58c41483153d8d, Actions run 49939165757). Current directives are nonblocking; scheduled world checks are independent of other domains and batch after time planning. Reactive fact updates, relationships, authoritative disclosure, blocking continuation, cross-domain consequences and more general agenda rules remain outstanding.

2026-12-16 — Added typed world development operation: GM establishes an objective narrative fact, optionally discloses a distinct belief to the affected actor and records a grievance change. Material changes trigger the affected director check at most once per fictional tick; repeated identical beliefs cannot reroll, existing unresolved directives remain intact, and independent agendas do not advance during reactive checks. Belief provenance links to the actual source operation; private truth remains outside player facts. Reactive tests PASS 3/3; full suite 88/88 (8fcee4e2dcc6742d30d4faa798eb9bf1966bcc13, Actions run 49940192810). Same-tick subsequent material changes are reflected at the next scheduled check. General relationships/reputation, dynamic actor registration, blocking time boundaries and typed cross-domain consequences remain outstanding.

2026-12-16 — World checks now run at actual time-planner boundaries in one incremental plan. Configured immediate obligations stop time at the selected directive, including at the exact target; preserve the original authorized endpoint and require recorded GM manifestation before explicit continuation. Existing reactive blockers also stop advancement. No speculative future draws or agenda progress. Multiple simultaneous blockers are handled in stable ID order. Interruption tests PASS 3/3; full suite 91/91 (99ae058d8cbe0ae3f138d90356f12fad98ca002a, Actions run 49945229023). Manifestation records the established scene/response, not automatic combat or player choice. General relationships, reactive checks across multiple affected tensions, typed consequence settlement and production authorization remain outstanding.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. Explicit enterprise and world period dispatch in a newly initialized module passed without synthetic mode. No production readiness or exhaustive domain coverage claimed.
