# Development target register

Status: ten development targets approved by the owner, 2026-12-16. All ten subsystem designs and integrated review complete; isolated implementation authorized 2026-12-16. Completion criteria below operationalize the approved outcomes; refine within scope during target design under F-005; request owner review only for reserved decisions. Integrated review completed under F-005 on 2026-12-16; implementation and validation evidence maintained in target records.

## Operating rules

- Work on one designated target at a time. Every activity must serve an approved target.
- Each approved target has a stable ID, objective, completion criteria, status and one corresponding file under `targets/`.
- Propose additions or scope changes, with justification and impact, before pursuing them. Owner approval is required to change the target register's scope.
- Close targets against their established completion criteria; reopen only for a concrete deficiency or superior alternative, with justification.
- Review the integrated design and interactions between targets before implementation.
- Maintain one authoritative record per target; avoid duplicate progress reports and handoffs.

## Approved targets

| ID | Target | Objective | Completion criteria | Status | Record |
|---|---|---|---|---|---|
| T001 | Engine Architecture | Establish engine boundaries, technology and campaign module integration. | Design: Document the selected architecture, responsibilities, technology choices and module contracts. Implementation: Demonstrate one engine loading distinct synthetic campaign modules without campaign-specific core changes. | PASS — isolated acceptance closed | [Record](targets/T001-architecture.md) |
| T002 | State and Persistence | Reliable, organized storage and retrieval of campaign information. | Design: Specify authoritative data ownership, state model and retrieval contracts. Implementation: Persist and retrieve representative state accurately across sessions without conflicting authoritative copies. | PASS — isolated acceptance closed | [Record](targets/T002-state-persistence.md) |
| T003 | Time and Activity | Automated fictional time, scheduling, concurrent activities and periodic processing. | Design: Specify time authorization, activity overlap, due work, periodic processing and interruption rules. Implementation: Demonstrate authorized time advancement, concurrent activities and correct due processing without skipped or duplicate work. | PASS — isolated acceptance closed | [Record](targets/T003-time-activity.md) |
| T004 | Economy | Automated commerce, finances, assets, investments and enterprises. | Design: Specify economic operations, ownership, settlement, valuation and aggregate enterprise processing. Implementation: Demonstrate accurate representative commerce, holdings and enterprise settlements without GM arithmetic. | PASS — isolated acceptance closed | [Record](targets/T004-economy.md) |
| T005 | Character Progression | Automated attributes, skills, abilities, advancement and conditions. | Design: Specify shared progression, conditions and campaign-specific rule boundaries. Implementation: Demonstrate correct advancement and condition changes under configured rules without manual GM calculations. | PASS — isolated acceptance closed | [Record](targets/T005-character-progression.md) |
| T006 | System Mechanics | Configurable rewards, missions, achievements, activation and evolution. | Design: Specify System configuration, eligibility, generation, delivery, consent and evolution. Implementation: Demonstrate configured rewards and progression of missions, achievements and System evolution with correct settlement. | PASS — isolated acceptance closed | [Record](targets/T006-system-mechanics.md) |
| T007 | World and Conflict | Independent world activity, NPC behavior, relationships and conflict escalation. | Design: Specify independent world activity and the Conflict and Escalation Director, including GM judgment boundaries. Implementation: Demonstrate independent activity and context-appropriate conflict/escalation without artificial scaling or compulsory adversity. | PASS — isolated acceptance closed | [Record](targets/T007-world-conflict.md) |
| T008 | Context and Continuity | Automatically prepare relevant information and preserve narrative continuity. | Design: Specify context selection, structured mechanics, narrative records and continuity. Implementation: Demonstrate compact, accurate scene context and continuity across sessions without manual reconstruction. | PASS — isolated acceptance closed | [Record](targets/T008-context-continuity.md) |
| T009 | Gameplay Operations | Minimal-input operations that automate complete gameplay objectives. | Design: Specify GM-facing operations, necessary inputs, results and player decision boundaries. Implementation: Demonstrate representative complete gameplay objectives with minimal inputs and no manual effect assembly. | PASS — isolated acceptance closed | [Record](targets/T009-gameplay-operations.md) |
| T010 | Reliability and Maintenance | Security, verification, recovery, testing and future upgrades. | Design: Specify authorization, verification, recovery, testing and upgrade strategy. Implementation: Demonstrate representative permission, integrity, recovery and upgrade checks in isolation. | PASS — isolated acceptance closed | [Record](targets/T010-reliability-maintenance.md) |

Current target: none. All ten approved development targets closed against representative isolated acceptance. Final source regression: 129/129 passed, Actions run 49958800780, tested commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. Production deployment and campaign adoption remain separate and unauthorized. No new development target added.

## Integrated review — 2026-12-16

Reviewed all ten designs together against F-001–F-005. Material gaps resolved in their existing target records: versioned module loading and domain boundaries (T001/T002); chronological processing and blocking vs optional requirements (T003/T007); exact money, accrual, ownership and source-linked effects (T004–T006); relevant verified context and minimal operation contracts (T008/T009); durable independent-verification gate, replay/recovery and implementation ordering (T010). No new subsystem, service or campaign rule was introduced. Simplification review retained one application, PostgreSQL, one MCP adapter, one coordinator and existing supporting services; rejected extra orchestration, search, caching and duplicated state. Design-level review and representative isolated implementation acceptance are complete. Actual authenticated production transport, installation and adoption remain separately authorized deployment gates; documented capability limits are not new development requirements.

## Individual target record convention

Use `targets/T001-short-name.md`, with the following concise sections: objective and scope; design and decisions; completed work and evidence; remaining requirements; closure. Keep the register's status synchronized with the record. Record only material evidence and decisions.
