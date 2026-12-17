# T004 — Economy

Status: PASS — approved representative isolated implementation acceptance closed.

## Objective and scope

Automated commerce, finances, assets, investments and enterprises.

## Completion criteria

- Design: Specify economic operations, ownership, settlement, valuation and aggregate enterprise processing.
- Implementation acceptance: Demonstrate accurate representative commerce, holdings and enterprise settlements without GM arithmetic.

Criteria are initial interpretations of the approved outcome, subject to review during design without scope expansion.

## Design and decisions

Delegated technical design under F-005, 2026-12-16. Campaign-specific rule values are not selected here.

### EC-01 — Commerce and financial state

Store recognized currencies and their precision, accounts and ownership/control, exact posted entries and balances, counterparties, transaction identity and reason, assets/title interests, valuation observations and enterprise state. Store exact monetary quantities as integer minor units or exact database numeric integers; exchange rates and fractional calculations use configured decimal rounding. Reject unsupported currency/precision rather than guess. Balances are mechanically maintained from settled entries; each movement reconciles debits and credits within its currency, with explicit external/issuance accounts where needed. No implicit exchange or universal valuation.

A purchase or sale takes identified buyer/seller, asset or service, agreed consideration and currency, purpose and actual player authority or mandate. Engine validates funds, title availability and restrictions, settles payment, creates/transfers ownership or records service fulfillment, applies configured System consequences and emits qualifying facts in one transaction. GM supplies price and qualitative item facts when not already known. Quote is not settlement. Refunds/partial reversals reference the original settled action and apply the original rule basis with cumulative bounds. Do not treat internal transfers, valuations or forecasts as genuine spending unless the campaign's explicit rule says so. The exact rebate eligibility/rate is a System module policy (T006), not a core assumption. No real payments or financial accounts.

### EC-02 — Holdings and valuations

Track quantity, legal/title owner, control, location/custody when relevant, asset category and acquisition provenance. Equity interests are fractional ownership with non-overlapping shares; control is distinct from title. A holding may have a dated currency-specific valuation and confidence/source; no automatic appraisal of unknown facts. Aggregate personal and controlled holdings with explicit consolidation rules, eliminating internal holdings/claims and preventing double counting enterprise equity and underlying assets. Keep liquid cash distinct from non-liquid value; return separate currency totals unless an actual supported conversion exists. An investment is a cash/ownership transaction, not simply an increase in wealth.

### EC-03 — Enterprises and delegation

Use aggregate enterprise records: ownership/control, manager and mandate, sector/market position, operational capacity, cash, asset links, revenue/cost rates or forecast model, retained profit, distribution policy, current projects and period cursor. Campaign supplies market calibration, rate model and exceptional rules. Ordinary periodic settlement computes realized receipts and actual costs, funded reinvestment/distributions, changes in capacity/valuation only when supported, and applicable System consequences. Process partial periods according to the campaign rule; split at ownership/operational changes. Reserve decisions and unfunded commitments stop or report exceptions rather than invent credit. GM supplies strategy, exceptional market facts and meaningful business decisions; software handles arithmetic and autonomous execution within mandate. Aggregate payroll, overhead and operating expense rather than simulate employees, taxes, invoices or filings. Use one due boundary per relevant period and batch portfolio work; no separate tool call per business.

### Acceptance examples

Purchase with a configured rebate and title; genuine external vs internal transfer; partial refund with original terms and replay; multi-currency holdings with unknown valuation; minority/controlling interests and consolidated net worth; partial-period enterprise acquisition and distribution; large portfolio processed by one operation with compact summary, no duplicated settlement or GM calculations. Benchmark representative 10/100/1,000/10,000 portfolios during validation, not a game cap.

### Integrated contract — economic settlement inputs and facts

Represent a monetary amount as currency_id plus exact minor-unit integer (string across JSON). Account opening balances are explicit source-linked postings. A posting group has transaction/source ID, accounts, amount, direction, currency and reason; balanced totals and available funds are checked before acceptance. Controlled ownership, beneficial title and actual external counterparty evidence determine the facts passed to System rules; no circular dependency where a predicted reward funds its triggering purchase unless an explicit campaign rule defines that financing. System grants use the economic service's issuance/posting path, not a separate balance field. A payment fact includes settled gross amount, payer, recipient, relevant ownership/control, purpose, source and occurrence tick. Refund facts include original settlement and cumulative refunded amount; configured benefit adjustment uses the original frozen entitlement terms and original source, not today's rate. An uncollectible adjustment becomes an explicit obligation or blocked settlement per configured policy, never an invented successful debit.

Maintain one source-linked asset/title record per acquisition or transfer; ordinary physical inventory and enterprise equity reference the same ownership authority. Value reports distinguish full enterprise values from proportionate attributable equity and consolidated controlled assets, using one defined basis per report; exclude internal duplicates and flag incomplete/unknown valuations. For period settlement, split by actual rate/ownership boundaries, preserve exact accrual remainders, and record one period/source identity per settled segment. System consequences use actual eligible postings, not forecast totals. Avoid a full portfolio recalculation on ordinary purchases; evaluate wealth milestones only when sufficient changed valuation facts support them. Aggregate enterprise periods and return totals plus exceptional IDs; detail remains on demand.

## Completed work and evidence

Target approved 2026-12-16. Delegated design documented against the target's design criteria; acceptance examples specified. No implementation or executable validation completed.

2026-12-16 — Initial relational commerce service implemented with exact integer minor units, explicit opening issuance, balanced source-linked postings, controlled-account internal/external classification, service purchase and bounded partial refund, indivisible asset title transfer, and owner-level cash/known-value/unknown-valuation reports. Uses shared coordinator and independent affected-record verification. Commerce integration PASS 5/5; total suite 42/42 (commit 231dc1fb3f2a27b79807029c10cdefbbd6c956b5, Actions run 49922559070). Enterprise periods, equity/consolidation, asset returns, actual authority and System benefit settlement remain outstanding; no real accounts or payment integrations.

2026-12-16 — Aggregate enterprise close implemented as a configured time-period handler, with exact fractional revenue/cost carry, explicit funded counterparties, direct equity allocation and distribution, source-linked balanced postings and compact verified totals. Unfunded or unsupported dependencies reject the entire transaction (no cursor advancement). Enterprise integration PASS 3/3; total suite 45/45 (commit 934df3b86fade9f96b1eb22373c85803618c88e8, Actions run 49924389574). Direct holdings remain separate from equity; consolidated wealth, title-return operations, changing rate/ownership terms, bounded interruption on funding exceptions and portfolio benchmarks remain outstanding. Distribution rounds down per holder at each actual close; residual remains in enterprise cash. No campaign-specific values selected outside fixtures.

2026-12-16 — Added indivisible asset full refund with latest-acquisition/title checks, explicit quoted equity valuations, direct attributable wealth and separate full controlled-enterprise equity reference (never additive), exact fractional minor-unit reporting, multiple currencies and unknown valuation flags. Added real PostgreSQL portfolio workload tests at 10/100/1,000/10,000 enterprises, measuring one verified close with compact result and replay. Initial suite 47/49 passed, two errors (Actions run 49926217134): reversed refund title direction and ambiguous PostgreSQL generate_series parameter types in benchmark setup. Corrected both; rerun PASS 49/49, no skips (a7c574e5da58a08a2a4872cdc709173d064d2f52, Actions run 49927240860). Portfolio close + independent verification timings: 10=0.070s, 100=0.200s, 1,000=1.728s, 10,000=14.419s; one objective per workload, compact receipts and exact replay verified. Direct equity only; corporate cross-holdings, partial-period ownership/terms changes, actual authority and System benefit integration remain outstanding. Full controlled-asset consolidation is not claimed; the report uses a single attributable-equity basis.

2026-12-16 — Added direct equity purchase and rate/distribution change objectives, automatically settling only the affected enterprise's elapsed interval under old terms before changing terms in the same verified transaction. Full or partial direct equity acquisitions use funded postings; control remains separate. No new game-specific mechanics. Ownership/rate change integration PASS 3/3; full suite 52/52 (0d25f8ec17cbe9885940556e185e54e009cb232a, Actions run 49928389007). Repeated portfolio benchmarks also passed; 10,000 enterprises in 6.536s in this run (CI timing varies). Unfunded closes still reject atomically rather than create a resumable funding exception; nested ownership, generalized controlled-asset consolidation, production authority and System-linked effects remain outstanding.

## Remaining requirements

No remaining work against the approved representative isolated acceptance criteria. Historical capability limitations remain documented above; deployment and campaign adoption are separate, and campaign-specific suitability must be reviewed before adoption.

## Closure

Approved design and representative implementation acceptance closed. Final isolated regression: 129/129 tests passed, GitHub Actions run 49958800780, source commit 67de4a9fb41c6d9283e05724b821f1bb7f23bccd. See T010 for integrated acceptance evidence and limitations. No production readiness or exhaustive domain coverage claimed.
