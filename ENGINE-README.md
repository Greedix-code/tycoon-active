# Tycoon Engine

Reusable simulation and gameplay machinery for independent Tycoon games. This repository is an engine baseline, not a campaign, campaign host or shared live runtime.

## Adopt the engine: mandatory copy rule

**Every new Tycoon game must copy a pinned, validated engine snapshot into its own independent repository. The source engine repository is read-only to campaign projects.**

- Copy `tycoon_engine/`, `sql/`, `requirements.txt` and the relevant automated tests/fixtures into the new game repository. Record upstream repository, exact source commit and engine version in the game repository.
- Own the copied engine outright within that game. The game's GM/developer may diagnose, repair and adapt the local engine under that game's authorization, including mechanical code when configuration alone is insufficient. Never stall a game merely because its copied engine differs from this baseline.
- Do not use a live upstream dependency, Git submodule, shared writable checkout or automatic synchronization. Do not push campaign fixes, settings, data or migrations back into this repository. Do not modify another game's copy.
- Potentially reusable improvements may be proposed separately to the engine project; only explicit engine-project authorization permits changing its baseline. Future games may choose a newer approved baseline; existing games do not automatically inherit changes.

## Start a new game project

Follow [campaign adoption](guardrails/deployment-preparation.md). The engine provides shared operations, persistence, time, economic settlement, progression, rewards and world/conflict machinery. Each game supplies its own module, initial state, infrastructure, gameplay decisions and local fixes. Use the existing [synthetic trade fixture](tests/fixtures/trade/) as a configuration template, not as campaign canon. The [training fixture](tests/fixtures/training/) demonstrates a smaller module.

## Validated baseline

Engine version: `0.1.0-dev`. Tested source commit: `6ed5798d8a6cf97e757b7a3acae801bf2d7e094e`. All ten approved development targets closed; 129/129 tests passed (CI run 50068056654). See [target register](guardrails/targets.md) and [reliability evidence](guardrails/targets/T010-reliability-maintenance.md). No real campaign has been installed here.

Run with Python 3.12:

```sh
python -m pip install -r requirements.txt
python -m unittest discover -s tests -v
python -m tycoon_engine tests/fixtures/trade
python -m tycoon_engine tests/fixtures/training
```

CI uses disposable PostgreSQL 16. Without TYCOON_TEST_ADMIN_DSN integration tests skip. Never point it at a campaign database: tests create and remove isolated databases and roles.
