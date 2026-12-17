# T001 — Engine Architecture

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Establish engine boundaries, technology and campaign module integration.

## Completion criteria

- Design: Document the selected architecture, responsibilities, technology choices and module contracts.
- Implementation acceptance: Demonstrate one engine loading distinct synthetic campaign modules without campaign-specific core changes.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

### A-01 — Deployment structure (approved 2026-12-16)

Use a modular monolith: one Tycoon Engine application per running instance, with internal mechanical subsystems, campaign modules and a thin MCP adapter. Bind each campaign session to its own authoritative state and versioned game module. The MCP adapter exposes complete gameplay operations; it does not own game rules. Database owns durable state; the application owns orchestration and shared mechanics. Campaign-specific rules and content remain separate from shared engine logic. Avoid separate services per subsystem, a general plugin marketplace or a universal RPG framework. Local and remote hosting are deployment choices, not different engines.

Rationale: reduce integration overhead and cross-service coordination while retaining clear internal boundaries. A single application is sufficient unless demonstrated requirements justify a more complex arrangement.

### A-02 — Technology selection (approved 2026-12-16)

- Python for shared mechanical logic and orchestration, with explicit typed contracts and exact integer/decimal arithmetic. Prefer one implementation language rather than splitting game logic between application code and SQL.
- PostgreSQL for durable state, atomic transactions, constraints and exact numeric storage. A local database or managed PostgreSQL host can be selected at deployment; no requirement for a new hosting provider. SQLite is a credible single-machine alternative but is not recommended as a second supported database; retaining PostgreSQL avoids a portability rewrite and preserves established engineering experience.
- Official Python MCP SDK for the thin typed interface, using standard transport appropriate to the actual client and hosting environment. Local ChatGPT connectivity remains to be validated; no assumption that a local server is directly accessible from every client.
- GitHub for versioned engine source, campaign configuration and tests; use existing backup infrastructure where appropriate. No additional workflow platform, web frontend, cache or message broker by default.

Use application code for rules, the database for storage and integrity, and MCP for communication. Exact package versions, connection configuration, security and recovery design are deferred to the relevant approved targets or implementation. No new infrastructure provisioned.

References checked 2026-12-16: https://github.com/modelcontextprotocol/python-sdk and https://www.postgresql.org/docs/current/datatype-numeric.html.

### A-03 — Campaign module architecture (approved 2026-12-16)

Each game supplies one versioned campaign module package, organized internally by System, world, characters, economy and progression as applicable. A manifest identifies the module, version, compatible engine version and enabled capabilities. The package contains structured rules/configuration, concise narrative reference material and initial setting data. Shared engine operations consume these through explicit domain contracts. Use configuration first; add reviewed Python extensions only when a campaign genuinely needs distinct mechanical behavior that configuration cannot express. Extensions use engine-defined interfaces and cannot independently commit state or override shared integrity rules.

The engine validates compatibility and required configuration before loading a campaign; incompatible or missing definitions prevent gameplay rather than silently applying defaults. Bind each campaign to its module version and separate persistent state. Module changes never silently rewrite existing campaign state; adoption and migration belong to T010. Precise domain schemas belong to their respective targets. No independently versioned submodule dependency graph, arbitrary scripting language or general plugin marketplace.

Rationale: one coherent package per game keeps authoring, versioning and loading simple while allowing distinct settings and mechanics without copying the engine.

### Integrated contract — package and application boundary

Use one installed, explicitly reviewed campaign package per campaign binding. Package manifest: module_id, module_version, supported_engine_versions, enabled_capabilities, relative configuration/content references and optional reviewed extension entry points. Pin the exact package digest and engine release; validate referenced files, domain definitions, required capabilities, cross-references and supported schema versions before activation. No arbitrary imports from supplied gameplay data. Disabled capabilities return a clear unsupported result and emit no effects. Initial content is imported once under explicit initialization authority; subsequent load never resets current state.

Application layers: MCP adapter -> typed objective service -> operation coordinator -> domain services -> shared transaction/repository layer. The domain service owns its writes; cross-domain changes are requested through its typed methods, within the same coordinator-owned transaction. Campaign extensions are trusted reviewed Python code, not a security sandbox; they receive read-only domain facts and return typed proposed changes, with no independent commits or external side effects. Validate results through the owning domain. Keep clock, randomness, transaction boundaries and persistence out of extension control. No separate service per domain.

## Completed work and evidence

Target approved 2026-12-16. Architecture design opened; A-01 through A-03 approved by owner. Design review: A-01 establishes the engine boundaries and responsibilities; A-02 selects the technology stack; A-03 establishes campaign package composition, compatibility, integration and extension boundaries. These satisfy T001's architectural design criteria. Domain schemas and concrete interfaces remain assigned to their respective targets. No engine implementation or module-loading acceptance completed. Isolated Docker-hosted MCP connectivity passed; see T010 evidence. This supports local hosting feasibility but does not establish production readiness.

2026-12-16 — Initial source slice: read-only package loader, exact engine compatibility and manifest schema checks, referenced-file digest, immutable loaded definitions, two distinct synthetic fixtures and focused unit tests. No domain-specific validation or extension execution yet. 11/11 package-loader tests passed at b8ccd559e35df2cec64a39d83262790b86a506be (Actions run 49917959868). Initial loader acceptance passed; integrated domain validation remains open.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. Data-only nonempty campaign initialization and rejection/rollback of invalid configurations passed. No production readiness or exhaustive domain coverage claimed.
