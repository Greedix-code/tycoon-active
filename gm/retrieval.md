# Retrieval and continuity policy — F-063

## Load by need, not by volume

Resolve main to an exact commit. Read the five mandatory bootstrap files listed in INDEX.md once per new campaign chat. Use the topic routes in INDEX.md for applicable approved material; retrieve full governing sections when needed. Do not automatically read the full decision ledger, design charter, historical handoffs or all private lore on every initialization or turn. For implementation/test planning, read game/test-process.md first; use its stable coverage IDs and retrieve phase evidence only as needed, not every historical open list. Reuse pinned reads while applicable; re-resolve when authorized changes or conflicting evidence require it. The approved live configuration and pinned engine contracts govern runtime use after authorized deployment.

Design documents currently group topics for review. During canon finalization, split into independently fetchable, coherent reference units; index by stable ID, title, tags, source path and relevant dependencies. Prefer exact path/record/field retrieval. Keep authoritative facts in one owning record; derived indexes and summaries route to sources and must not override them. Batch related reads where supported. Expand only when the decision requires more context. Never substitute a short synopsis for required authoritative rules or verification.

## Flexible targets

- Mandatory initialization: under 1,500 words.
- Individual reference document: preferably under 500 words.
- Routine NPC profile: 100–200 words.
- Current handoff: under 500 words.
- Historical material: on demand; unchanged pinned facts reused.
- Dynamic state: targeted field projections for reads; sufficient exact data and independent checks for mutations under pinned runtime contract.

Use separate coherent records for attributes, skills, possessions, mandates, relationships, activities, knowledge and threads rather than an ever-growing aggregate. Store static truth in Git and evolving facts in live state only after authorized independent deployment. Maintain stable identifiers and knowledge/visibility boundaries. Compact handoffs point to source records, pending decisions and verified revision/identity; they are not another save. Historical versions remain available via Git; never treat snapshots or generated summaries as current authority.

## Acceptance

Benchmark representative initialization, routine turns, targeted NPC/knowledge retrieval, status, time skips and verified financial/nonfinancial settlement using isolated tests or authorized test deployment. Measure returned size, connector call count, elapsed retrieval and end-to-end time where observable, and retrieval accuracy against authority. Compare targeted versus broad retrieval with identical requested facts; exercise stale/missing index and fallback cases. Keep integrity, authority, RNG, permissions and recovery guards intact. No performance claim until measured; avoid excessive fragmentation or additional calls solely to meet word targets.

Historical evidence: original campaign gm/performance.md, engine/retrieval-index.json, engine/compile_continuity.py and gm/continuity.md at c4f6833a243172b435cc805d042a068d5dc6861f. Reuse engineering lessons only, not old mechanics, live state, schemas or IDs.
