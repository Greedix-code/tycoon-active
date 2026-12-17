# Tycoon III — campaign index

## Current lifecycle

Assembled under explicit owner authority; integrated implementation and isolated development testing authorized 2026-12-17. Integrated runtime validation, deployment and gameplay each require separate authorization. No active live binding. [Workspace status](workspace-status.json).

## Authoritative references

- [Assembly record](campaign/assembly.md): approved scope, source pins, ownership boundaries and design review disposition.
- [Implementation and acceptance register](campaign/implementation-register.md): ordered work packages, gates and evidence requirements; not completed implementation.
- [Provenance](campaign/provenance.json): exact adopted sources and module paths.
- [GM-only assembly bindings](campaign/gm-only/assembly-bindings.md): private canonical decisions and integration details. GM-only; do not disclose in routine review.
- [Permanent gameplay UI](guardrails/gameplay-ui.md): owner-approved interface and conversation protocols.
- [Engine adoption policy](guardrails/deployment-preparation.md) and [baseline reference](ENGINE-README.md): independent local code, no live upstream.
- [Adopted Library index](LIBRARY-INDEX.md), [design UI](design-ui.md) and [category procedures](procedures/category-design.md): reference copies, not runtime services.

## Selected modules

- [System 001 v1.0](modules/system/system-001/README.md) — separate GM-only specification in module directory.
- [Veiled Horizons v1.0](modules/world/world-001/README.md) — separate GM-only specification in module directory.
- [Adrian Vale v1.0](modules/protagonist/protagonist-001/README.md) — separate GM-only specification in module directory.
- [Ascendant Pathways v1.0](modules/progression/progression-001/README.md) — separate GM-only specification in module directory.
- [Meridian Commerce v1.0](modules/economy/economy-001/README.md) — separate GM-only specification in module directory.
- [Living Chronicle v1.0](modules/narrative/narrative-001/README.md) — separate GM-only specification in module directory.
- [Independent Lives v1.0](modules/characters/characters-001/README.md) — separate GM-only specification in module directory.
- [Purposeful Time v1.0](modules/activities/activities-001/README.md) — separate GM-only specification in module directory.
- [Organic Pressure v1.0](modules/conflict/conflict-001/README.md) — separate GM-only specification in module directory.
- [Infinite Repertoire v1.0](modules/content/content-001/README.md) — separate GM-only specification in module directory.

## Operating policy

The approved local modules and assembly bindings are authoritative for Tycoon III, subject to prior owner decisions. Shared engine code in this repository is the local editable baseline once implementation is authorized. No changes to original engine, Library, archived campaigns, or infrastructure without appropriate distinct authority. Synthetic test fixtures are not canon. Use fresh campaign identifiers, verified principal binding and disposable validation databases; never load historical campaign state or credentials. Existing infrastructure is unbound; reuse only following explicit deployment authorization and suitability checks.

A restricted development package exists; no live initialization or launch-ready runtime package exists. See [implementation evidence](campaign/implementation-evidence.md). Do not start gameplay from this document. Maintain concise handoffs, actual evidence, separate approval gates and discovery preservation.
