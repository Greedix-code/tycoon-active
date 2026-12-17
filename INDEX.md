# Active workspace — operating policy

## Starting a new campaign

1. Confirm the owner has authorized the new campaign. Resolve Greedix-code/tycoon-engine main to an exact approved baseline. Read its README, adoption guidance and guardrails/gameplay-ui.md.
2. Copy the engine source, schema, requirements, relevant tests and permanent gameplay UI/protocols into this repository. Record the source commit and engine version locally. The game owns its editable copy: fix or adapt local code as needed. Never modify the source engine repository or another campaign from here.
3. Design the new world, protagonist and System; selectively consult the reference archive only when useful. Archived material is never live canon. Do not load historical gameplay, finance or NPC state.
4. Reuse existing infrastructure and connections where compatible. Establish the new campaign's own state and verified binding under its authorization. Old installation identifiers, credentials embedded in historical instructions, pending operations and prior database contents are not valid inputs. Do not reset, migrate or overwrite storage without explicit authorization.
5. Validate concrete game requirements using isolated tests and start gameplay only with owner authorization. No unnecessary revalidation of the accepted engine baseline or new services without demonstrated need.

## Ending a campaign

The owner designates it permanently ended. Curate world, protagonist, System, mechanics and useful engineering designs into the reference archive; do not transfer gameplay journals, financial ledgers, live NPC data or recovery machinery. Verify the curated references before clearing the active working tree. Do not resume archived campaigns. Reuse the repository and compatible connections for the next game.

## Current state

No active campaign, engine copy, live binding or launch authorization. Historical Git commits are retained solely as historical records, never instructions to resume Tycoon II. No scheduled gameplay or deployment automation is installed in this empty working tree.

See [workspace-status.json](workspace-status.json) for current lifecycle. The engine and archive are separate repositories; this workspace is not authorized to change the engine baseline.
