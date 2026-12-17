# Library Module Design UI — v1.2

Status: owner-approved, 2026-12-17. Applies to every design module category in this library. Adapted from the Tycoon Engine gameplay UI standard, with the approved interactive design prototype as the presentation model. This is a conversational design convention, not software, a runtime dependency or a gameplay rule.

## Before every design round

Review the [Preserve discovery principle](README.md#preserve-discovery--owner-direction-2026-12-17). The owner is also the future player. Present choices about direction and experience, not unnecessary spoilers. Keep delegated discovery-sensitive specifics out of toggle descriptions, custom-instruction prompts, submission summaries and ordinary replies. Ask for authority at the appropriate level of abstraction; disclose specifics only when explicitly requested or necessary for a material owner decision, with a spoiler warning where applicable.

## Presentation

Owner direction, 2026-12-17: begin every design-round response with a complete stage/status tracker for the current module. Show numbered stages, complete/current/pending (or delegated where still unresolved), completed count out of total, and separate final approval/stocking status. Update only from recorded decisions; distinguish delegated completion from owner selection and do not count unsubmitted controls as completed. Keep this compact and spoiler-free. Apply across subsequent categories as well.

Conduct design discussions in concise analytical Marlowe Mode. Organize each design round into coherent, numbered decision sections. Present only the subjects relevant to the current round; do not force a complete module into one long form.

For each section:
- Display a short descriptive heading.
- Present meaningful options as individually selectable, full-width toggle cards, stacked vertically. Each card contains a selection indicator, bold option name and concise explanatory text describing its defining characteristics and practical implications. Identify the recommended option when justified; recommendations are advisory, not preselected.
- Use a subtle border and distinct selected state. Clicking anywhere on a card selects it; clicking a selected card deselects it. Exclusive alternatives permit one selection; independent choices may permit multiple selections.
- Provide an independent multiline **Additional instructions** field immediately below the options, with a prompt such as “Modify the selected option or propose a different design...”. Free text may supplement, modify or replace any presented choice. Include a custom-design option where useful.

## Consolidated action area

At the bottom of the design round, show the number of sections addressed out of the total, a Reset control and a single **Submit selections** button. A section is addressed if it contains an explicit selection or nonblank instructions.

All choices and instructions start unset/empty. Toggle and text edits remain local until submission. Reset clears the current form's choices and notes. Disable submission when no section is addressed. Submit exactly one consolidated message identifying the module/design round, each section's explicit selection(s) or undecided status, and its additional instructions.

## Decision handling

Unanswered sections remain undecided; recommendations, untouched choices and example content are not approvals. Interpret custom instructions as part of the corresponding selection; resolve material contradictions before recording decisions. Permit partial submissions and ordinary free-form replies. Review selected directions in context, explain consequential conflicts or tradeoffs concisely, and distinguish agreed design decisions from outstanding proposals. Do not infer approval of unrelated mechanics, campaign adoption, implementation or deployment.

Use real interactive controls where the chat client supports them. If unavailable, provide the same section headings, named options with descriptions and a concise way to reply with combined selections and per-section instructions.

## Visual example (illustrative only)

**01 — Design subject**

- ○ **Recommended option** — Brief description of its characteristics and implications. (Recommended)
- ○ **Alternative option** — Brief description of the different behavior or tradeoff.
- ○ **Custom design** — Define an alternative in the instructions below.

**Additional instructions:** [multiline text field]

Repeat for relevant sections, then display: addressed count | Reset | Submit selections.

The UI is category-neutral. The example options establish no actual module mechanics. The library remains a reference warehouse; selected designs are copied into the active campaign repository only when chosen.
