# Foundational decisions

Approved by the owner during Tycoon Engine foundation discussions, 2026-12-16. These govern all targets. Reopen only with concrete justification and owner approval.

## F-001 — Purpose

Tycoon Engine is a specialized, reusable gameplay and simulation engine for the Tycoon game series, designed to automate mechanical processes, support distinct campaign settings and minimize the GM's operational workload while preserving creative freedom and player agency.

One engine supports distinct Tycoon campaigns through game-specific modules. Shared mechanics belong in the engine; setting-specific rules, System configuration, world and character content belong in modules. Do not build a universal RPG framework or duplicate the engine for each campaign.

## F-002 — Conflict and Escalation Director

Native engine capability determines when conflict and escalation arise according to independent circumstances, personalities, competing interests and campaign-specific configuration. Do not default to peaceful resolutions, manufacture adversity or scale opposition to the protagonist. The engine determines when narrative pressure arises; the GM determines how it manifests.

## F-003 — GM cognitive efficiency

Never require the GM to calculate, retrieve, reconcile or interpret information that the engine can reliably prepare itself.

The GM makes judgments. The software performs work.

Prioritize simple operations, minimal calls, automatic calculations, targeted retrieval and concise results. Use structured data for mechanics and concise prose where useful for narrative. Justify internal complexity by reductions in recurring GM effort. Preserve a streamlined fictional simulacrum, not comprehensive real-world simulation.

## F-004 — Development guardrails

Maintain an approved target register and one authoritative file per target. Work on one target at a time; propose and approve scope changes before pursuing them. Verify completion against explicit criteria. Review integrated design before coding. Avoid duplicate administrative documentation.

## F-005 — Delegated technical design (approved 2026-12-16)

The owner delegates technical design decisions within the ten approved targets and the established purpose and guardrails. No individual approval checkpoint is required for routine engineering decisions. Record them as delegated decisions, not as individually reviewed owner decisions. Seek owner input only for material changes to intended gameplay, approved scope, foundational principles, cost, deployment or other reserved authority. Complete and review the integrated design before coding. This delegation does not authorize production changes, campaign adoption or destructive operations.

## Standing boundaries

The private Greedix-code/tycoon-engine repository is the development authority. Prior engines and campaigns are reference material only; do not modify their source, infrastructure or state without explicit authorization. Development, validation, deployment and campaign adoption are separate activities. The ten-target scope is approved in targets.md; technology selection is approved in T001 (A-02).
