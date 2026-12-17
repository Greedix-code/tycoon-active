# Campaign adoption — independent engine copy

Owner-approved policy, 2026-12-17. This document guides future game projects; it is not an installation task for the Tycoon Engine project.

## Required starting point

Read the engine README and copy the validated snapshot from Greedix-code/tycoon-engine into the new game's own repository. The validated engine code is identified by commit 6ed5798d8a6cf97e757b7a3acae801bf2d7e094e, engine version 0.1.0-dev, CI run 50068056654 (129/129 tests passed). Copy the accompanying current adoption guidance as well.

Copy tycoon_engine/, sql/, requirements.txt and tests/ (including fixtures), preserving their relative paths. Use the synthetic trade fixture as an editable example of the complete configuration layout; the training fixture illustrates a smaller configuration. Neither is game canon. Record baseline repository, commit and engine version in the destination repository. No live upstream dependency or automatic synchronization.

## Authority boundary — mandatory

The engine source repository is read-only to every game project. All campaign-specific changes, mechanical fixes, schema changes, tests and deployment work belong to that game's independent copy and infrastructure, subject to its own authorization. Do not require permission to modify the original engine as a prerequisite to fixing a local game problem. Do not modify another game's copy. Do not push changes upstream; any proposed shared improvement requires separate authorization in the engine project.

## Game-project responsibilities

1. Define the setting, System configuration, characters, initial state and distinctive mechanics. Adapt the copied engine if configuration alone is insufficient. Validate the module using the included loader, and test actual required mechanics against the copied engine.
2. When authorized in the game project, install its own database and restricted runtime role using the copied SQL and tested grants in PersistenceTest.setUp. Keep administrative credentials outside gameplay. Use initialize_campaign for fresh installations; never silently reset or migrate an existing campaign.
3. Connect the copied typed gameplay interface to its trusted host-bound GM service. Reuse the existing local Docker and secure tunnel approach where suitable. Validate actual access behavior during the game's smoke test. No separate external identity service is mandated; stop on a concrete access-control failure. The isolated test adapter is not a ready-to-expose production listener.
4. Preserve transaction verification, exact request replay, pinned state compatibility and private checkpoint recovery. Validate representative game-specific changes using disposable test data; do not point the integration tests at a live campaign. Keep backup retention and any migration/adoption work within the game project.

These responsibilities are future game work, not unfinished engine development. No campaign selection, provisioning, installation, launch, hosting or additional service is required in this repository. The ten approved development targets remain closed.
