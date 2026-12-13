# Multiversal Ascension System — detailed review draft v0.1

Status: mixed approved decisions and review proposals, not deployed implementation. Section 1 wealth gameplay design is approved under F-016–F-018; technical implementation and validation remain outstanding. Reward rarity names and initial odds approved under F-019; Primordial styling approved under F-020. Reward families, initial weights and contextual delivery approved under F-021–F-022; individual reward selection and quality approved under F-023; technical RNG integration and pool exhaustion details remain outstanding. Daily recurring draw reserve approved under F-024; Awakening Gift approved under F-025. Mission framework and RNG-driven issuance approved under F-026–F-027; mission reward framework approved under F-028; enhanced draw odds approved under F-029; technical implementation remains outstanding. Other detailed sections remain proposals. Review one section at a time. Owner approved initial 200% eligible expenditure rebate and general reward architecture (F-016), not all details below. Owner explicitly requires a substantially developed System and prelaunch validation to avoid repeated foundational revisions. F-008–F-010 govern. No fictional state, reward results, or deployment authorized.

## Design goals
A permanent loyal advantage, not an employer, generic quest dispenser or narrowly tailored research assistant. Reliable financial freedom; meaningful, truly randomized acquisition; qualitative evolution; frictionless integration; optional goals; unlimited personal ambition. Surprise should come from what is gained and what possibilities open, not contrived penalties. No compulsory tasks, artificial caps on power, or rubber-banding the world. Preserve independent earned growth and player authority.

## 1. Wealth — approved gameplay design (F-016–F-018)

All genuine settled expenditures made by Adrian or his controlled organizations qualify by default, including autonomous organizational expenditure from the organization's own revenue. Initial rebate is 200% of eligible expenditure, paid to Adrian's personal account. No positive eligibility catalog, spending caps, cooldowns, diminishing returns or artificial financial scrutiny. The System's funds are legitimate within the fictional economy. Ordinary profitable resale does not invalidate an honest purchase.

### Annotated denial list
- Transfers between Adrian's own accounts or controlled entities: no genuine external expenditure; do not count internal funding as well as the actual outgoing expenditure.
- Direct or indirect payments to himself: exclude circular/self-payment arrangements that merely recycle his wealth.
- Fabricated transactions: no actual expenditure occurred; canceled or unsettled transactions are not yet expenditures.
- Refunded or reversed transactions: adjust the original rebate proportionately for the reversed basis; genuine unreversed expenditure remains eligible.

Do not add category-wide exclusions by inference. Genuine external gifts, donations, investments, compensation and commercial expenditure qualify under the same default rule. Preserve authorization and ownership boundaries; rebate eligibility does not authorize spending. Ordinary payments by independently operating controlled organizations within their mandates qualify without requiring personal approval for each expense.

### Implementation details (delegated design; not yet validated)
- Settle expenditure and associated rebate atomically using exact decimal amounts and stable settlement IDs. Example: pay 4,000 at 2x, receive 8,000 rebate; a 10,000 starting balance becomes 14,000. Organization spending 10 million externally yields a 20 million personal rebate, distinct from company accounts.
- Refund adjustment uses original multiplier, not current evolution rate. Example: 1,000 refund on original 2x expenditure reverses 2,000 rebate. Exact handling of involuntary reversal with insufficient funds remains an implementation issue; avoid surprise insolvency and do not invent a new penalty.
- One rebate per genuine settled expenditure; idempotent replay, partial refunds and precision to be validated before launch. Currency denomination and precision remain open.
- If a transaction's eligibility is genuinely ambiguous, resolve by the default rule and explicit denials, not a hidden whitelist. No new exclusions without owner approval.

## 2. Acquisition — proposed reward design
A draw is a genuine grant from across realities. No hidden forced category based on the protagonist's present activity, GM selection of rarity, rerolls because an outcome is inconvenient, or forced use of a reward. Broad acquisition, not a shop disguised as a lottery.

### Baseline rarity distribution — approved names and odds (F-019)

Nine absolute multiversal significance bands. Rarity describes intrinsic capability and scope, never merely usefulness to Adrian at his current stage. All nine tiers are available from awakening; no stage-based lockout or worthless filler. Scope illustrations guide subsequent calibration against the cultivation/cosmology design, without implying fixed ultimate limits.

| Band | Weight (basis points) | Illustrative capability scope |
|---|---:|---|
| Common | 3000 | Quality mortal resources |
| Uncommon | 2700 | Exceptional mortal capabilities |
| Rare | 2300 | Extraordinary supernatural capabilities |
| Epic | 1300 | Beyond ordinary mortal limitations |
| Legendary | 500 | Immortal-level capabilities |
| Mythic | 140 | Manipulation of fundamental natural laws |
| Divine | 45 | Authority over fundamental laws |
| Transcendent | 12 | Beyond conventional universal laws |
| Primordial | 3 | Foundational principles of existence |

Total 10,000. Cumulative: Rare+ 43%, Epic+ 20%, Legendary+ 7%, Mythic+ 2%, Divine+ 0.6%, Transcendent+ 0.15%, Primordial 0.03%. These are initial standard draw probabilities; future evolution changes require reviewed rules. Tier is distinct from quantity, restrictions, integration requirements and current usability. No meaningless inflation or underdelivery of high-tier rewards.

### Rarity presentation — approved (F-020)
Obsidian Crimson: deep crimson (#991b36 accents) and near-black (#180409/#26070e), silver-white lettering (#fff1f2), distinctive nine-point sigil, dedicated special acquisition banner. Readable explicit tier label, not color alone; visually distinct from Legendary gold and Mythic bright red. Exact rendering can adapt to client capabilities while preserving identity. No fictional acquisition implied.

### Independent family distribution — approved (F-022)
| Family | Weight (basis points) |
|---|---:|
| Cultivation methods and inheritances | 1300 |
| Physiques, bloodlines and innate traits | 1000 |
| Skills, mastery and knowledge | 1400 |
| Artifacts, tools and equipment | 1300 |
| Consumables and materials | 1200 |
| Technology and blueprints | 1100 |
| Property, enterprises and productive assets | 1000 |
| Opportunities, access, domains and travel | 900 |
| Companions and other unusual capabilities | 800 |

Total 10,000. Independent rolls for tier and family are approved. Approved individual selection: select an actual eligible entry from a versioned precommitted weighted pool for that combination. Every enabled combination must be populated and capable of honoring the drawn tier before use. No need for real-world copyrighted franchise tie-ins. Categories are not quotas or mutually exclusive descriptions of a reward; each entry has a single draw family to avoid double weighting. No category drift based on current activities. Companion grants must preserve independent agency; a companion opportunity is not automatic ownership of a person.

### Coverage and contextual delivery — approved (F-021–F-022)
Owner favors the nine reward families. Ensure broad coverage, including social legacy/standing (e.g. legitimate succession to the estate and prestige of a powerful extinct family, without replacing identity or imposing obligations), rare bespoke/prototype vehicles, exclusive access or membership credentials, and property. These examples are illustrative, not separately favored categories, guarantees or increased weights. Legacy/access rewards must have credible, concrete benefits and not dictate independent NPC relationships.
Owner requires property to be useful in Adrian's operating area. Approved general delivery rule: preserve independently randomized tier, family and reward concept; for fungible location-dependent assets (property, vehicles, businesses, memberships), establish locally accessible placement, ownership and delivery in the current operating area. Do not alter a reward whose intrinsic identity depends on a specific distant location or other reality; make its access route clear. Contextual placement is not category bias or a reroll. Family odds and individual selection architecture are approved; technical implementation remains to be validated.

### Value and freshness — approved protections (F-023)
- Each reward has a defined name, intrinsic tier, family, concrete effect, quantity, scope, activation/integration requirements, duration if finite, and applicable limitations. Do not replace specificity with a vague future promise. Significant effects must be reflected in actual records and later narrative.
- Common still means useful; no junk filler, empty results, token fragments with no usable path, or ordinary trinkets masquerading as supernatural rewards.
- Powerful but presently unusable grants remain secure and inspectable, with clear routes to use. No confiscation or forced delay purely for balancing. If the declared reward includes safe integration, provide it; do not impose new requirements afterward. Genuine explicit prerequisites of a reward can exist.
- Stackable repeats add value; redundant unique grants use a predeclared non-wasteful equivalent policy. Do not silently reroll or weaken rarity. Approved policy: exclude already-owned nonrepeatable entries before individual selection within same tier/family. Stackable duplicates allowed. Exact exhaustion policy and pool update authority require review; preserve any committed outcome and never reroll tier/family. Avoid intentionally tiny pools.
- Player may inspect, store, use, study, trade or decline use within established rules. No automatic permanent body/soul changes, companion contracts, travel or commitments just because an item was drawn.

### Randomness integrity — proposed technical design
Pinned engine release v0.1.0-rc.1, contracts/runtime-v0.1.md at 071e4f826a5403a103c2c96e848f5008daad3c97, supports privately generated seeds, named RNG streams, rng.draw bounded integer results and exact receipts; commit is atomic/idempotent for identical requests; resolve validates without previewing RNG results. No claim that the engine alone implements reward selection or prevents every misuse by a trusted GM.

- Register separate named streams for rarity, family and individual reward selection; unrelated world randomness uses other streams. No GM seed selection, external model-generated rolls or outcome previews.
- Freeze the exact rarity/family table versions, reward pool version, eligibility rules and owned-unique snapshot before resolving a draw. Use exact integer cumulative intervals in stable order: rarity/family each draw from [0,10000); individual selection from [0,total eligible integer weight). Exclude only predeclared ineligible entries, never based on a revealed result. No empty enabled combinations: initial coverage of all 81 required; define and validate exhaustion handling before launch. No rarity or family reroll on exhaustion.
- Use stable entitlement and draw IDs, bind request to loaded installation/revision/epoch/config and versioned inputs. Prefer atomic consume + three draws + grant + receipt through a reviewed campaign module if supported; otherwise durable committed outcome steps and exact settlement, never abandon a committed roll in favor of a replacement. Verify actual module interface before implementation.
- Record pool/table versions, stream results and selected stable entry ID, entitlement consumption and resulting grant. Verify committed receipt before narrating. Retry exact same request, inspect and reconcile interruption, no additional draw unless separately entitled. No resetting seeds or advancing streams to seek a favorable result.
- GM authors pool entries, intrinsic powers and contextual delivery within predeclared constraints. Pool changes only prospectively, independently of active draw results, private version history retained; no arbitrary reweighting or post-roll weakening. Actual owner-visible draw summary can show rolled tier/family and reward, with optional audit of resolved rolls without exposing seeds or undiscovered entries.
- Acceptance: prove interval boundaries, version binding, distribution within appropriate statistical tolerance, all combinations and repeat exclusions, interruption/retry idempotency, prospective pool maintenance and no extra draw on failed delivery. Synthetic testing only until deployment authorized. Separate streams and deterministic reward mapping are proposed technical design, not implemented or independently tested campaign guarantees.

## 3. Draw entitlements and pacing — mixed approved and proposed
- Awakening Gift (approved F-025): one-time 100,000 in fictional starting capital, nine standard fully randomized draws using approved rarity/family/selection rules, immediate access to all initial System functions, and a guaranteed female personal assistant. The capital is a grant, not an expenditure/rebate; do not count it as a random draw. No preselected jackpot, rarity lockout or compulsory mission. The assistant is a genuine person with absolute loyalty, exceptional executive and personal management competence, proactive initiative, discretion, adaptability and credible professional identity. Preserve independent personality, judgment and agency; no automatic romantic relationship or manufactured affection. She handles routine personal and business matters, recruitment, management, research, arrangements and delegated objectives within actual mandates; presents meaningful opportunities and escalates consequential reserved decisions. She has meaningful growth potential rather than becoming artificially obsolete. Exact identity, background, personality and introduction are GM-private creative details for later preparation. Do not generate actual character/state or resolve draws before authorized genesis/gameplay.
- Recurring reserve (approved F-024): one standard draw credit per elapsed fictional day, accumulated automatically during authorized time spans, never real time; no expiration, daily login demands or mandatory check-in. This is a supplementary opportunity, not a time gate for cultivation or any other progress. Exact fictional clock boundary, accrual origin and idempotent settlement require implementation and validation.
- Optional missions (framework and issuance approved F-026–F-027): Opportunity (introduce possibilities), Ambition (support independently expressed objectives), Challenge (extraordinary accomplishments or experiences). All voluntary; no failure/refusal penalties, no expiration unless inherently time-sensitive and disclosed, no retroactive changes, delegated accomplishments count. Player-facing objectives use short plain-language descriptions, clear completion criteria and disclosed rewards; Adrian and competent delegates handle technical/administrative complexity. No repetitive trivial tasks. Mission offers and outcomes persist; no forced acceptance or action.
  - Mandatory owner refinement: RNG-driven mission issuance, not reliance on GM remembering to issue organic offers. Use dedicated mission RNG stream separate from reward streams. Approved trigger probabilities: each elapsed fictional day 30%; significant new opportunity 40%; major personal accomplishment 50%; new region or major world discovery 60%. Stable event IDs, qualifying-event definitions, deduplication of overlapping event triggers and recorded checks required; daily checks must execute even in quiet periods and authorized time skips. No extra rolls for admin turns or routine repeated actions. A successful check must produce a concrete optional mission from valid templates/context; GM may supply creative details but cannot discard successful checks. Approved seven-day backstop: if no mission issued by the seventh daily boundary since last issuance (or awakening), guarantee an offer at that check; reset on actual issuance, not acceptance/completion. Do not infer new player authority or advance time to generate missions. Probabilities and backstop approved; exact qualifying-event definitions and technical integration remain to be developed and validated.
  - Player-facing display: title, one concise actionable objective, reward, and deadline only if applicable; explain technical execution on request, not as mandatory player homework. Approved mission rewards (F-028): significance of objective determines reward, not difficulty relative to Adrian's current capabilities. Minor 1–3 standard draws; Moderate 3–6 standard draws; Major 6–9 standard draws; Extraordinary enhanced draws or exceptional rewards; Historic unique rewards or substantial reward packages. Standard, Premium and Supreme classifications and initial odds approved (F-028–F-029); enhanced classes improve higher-rarity probabilities and retain access to all families and genuine randomness. Specific guaranteed rewards may be offered where appropriate, with disclosed terms. Award allocation within approved bands remains to be specified and validated.
- Achievements: genuinely significant first accomplishments across wealth, cultivation, mastery, influence, discovery, creation and other pursuits can grant one or more disclosed credits. Stable milestone identities prevent double awards; no farming trivial micro-actions. No compulsory mission dependency. Draft milestone eligibility rubric and exact award schedule still needed.
- Surprise opportunities: GM may introduce meaningful world/System opportunities; random checks only where explicitly specified, not mandatory each turn. No hidden per-turn quota; no arbitrary draw minting to make a scene succeed.
- Evolution: new features plus defined rewards/credits at achieved thresholds; no obligation to claim/use an item immediately.
- Draw credits are persistent entitlements, distinct from actual reward outcomes. Player can accumulate and batch draws; each resolves independently with receipt and secure resulting grant. No spending ordinary wealth on unlimited random rolls by default; financial growth should not trivialize every other acquisition. Future special pools/focused draws may be added only through reviewed evolution rules.
- Reserve and milestones should supplement player-led progress, not reward idle time as the sole optimal path. Long authorized time skips accrue valid credits and resolve relevant scheduled events without player-facing bookkeeping.

### Draw classifications — approved initial rarity tables (F-029)

All weights are integer basis points, each column totals 10,000. Enhanced classes affect rarity only; family weights, independent individual selection, contextual delivery, reward protections and access to every rarity remain unchanged.

| Rarity | Standard | Premium | Supreme |
|---|---:|---:|---:|
| Common | 3000 | 1000 | 200 |
| Uncommon | 2700 | 2000 | 800 |
| Rare | 2300 | 3000 | 2000 |
| Epic | 1300 | 2500 | 3500 |
| Legendary | 500 | 1000 | 2300 |
| Mythic | 140 | 350 | 800 |
| Divine | 45 | 110 | 300 |
| Transcendent | 12 | 32 | 80 |
| Primordial | 3 | 8 | 20 |

Cumulative Legendary+ odds: 7%, 15%, 35%; Mythic+: 2%, 5%, 12%; Divine+: 0.6%, 1.5%, 4%; Transcendent+: 0.15%, 0.4%, 1%; Primordial: 0.03%, 0.08%, 0.2%. No rarity floor, guaranteed jackpot or additional reroll for enhanced classes. Bind draw class and applicable versioned table to the entitlement and draw; preserve disclosed/earned terms. Future evolution changes require reviewed rules. Technical interval mapping and settlement tests remain outstanding.

## 4. Evolution — proposed model
System stages are distinct from cultivation realm and other personal measures. Growth should be achievable through multiple paths. No hidden required mission chain, compulsory purchases, daily streak, or universal character XP.
Proposed evolution currency: Ascension milestones, meaning genuine first qualitative achievements. A milestone ledger tracks scope and provenance; meaningful financial independence, real breakthroughs, original mastery, lasting influence and world discovery can qualify. Do not award a point for every purchase, practice session or redundant possession. Exact threshold/qualification table and early/late cadence remain open and must be completed before approval. Avoid subjective invisible gates; expose progress and requirements for the next evolution, keep future unlock details private. Reward rarity and earned advancement are independent; lucky draws may create opportunities for milestones, not automatically substitute for actually achieving them unless rule expressly says so.
Each evolution should materially change how the System can serve Adrian (new functional capabilities or meaningful expansion), not merely increment cashback. No artificial ceilings on future capabilities. Do not disclose the future unlock catalog here; require a private versioned evolution plan with first three stages concretely defined and extensible later-stage rules, approved at the appropriate abstraction level. Preserve existing entitlements, earned rewards, current capability and acquisition terms through evolution. A rate change applies prospectively, not to past spending/refunds. Exact next stage conditions, multipliers, costs and odds not approved.

## 5. Integration, inventory and assistance — proposal
Unlimited ordinary System inventory capacity for compatible items, with organized summaries/search and immediate retrieval where authorized and physically appropriate. Do not require slots, sorting or weight management; define boundaries for living entities, real estate, active commitments and hazardous artifacts. Property is represented as ownership, not stored as a building in a pocket. Acquired knowledge and skills distinguish information from actual mastery; grant the exact promised ability, with immediate integration where explicitly part of reward. System may explain, appraise, organize, compare, identify options and support authorized action; no lies, coercion, forced choices or hidden agenda. It need not be omniscient about all external facts; clearly distinguish known information and uncertainty. GM does not use the System to manufacture an endless mandatory tutorial. Status is concise on request and at meaningful changes, not a per-turn wall of statistics. Appearance/Charm, Luck and personal attributes are to be addressed in separate character mechanics, not silently inherited.

## 6. Runtime design boundary
Pinned core supports exact receipt-bound RNG draws, typed records, scheduling and optional ledger. It does NOT implement rebate, weighted loot, eligibility or evolution. Propose campaign-specific trusted module(s) only for deterministic invariants that justify them; GM handles narrative generation, future lore and qualitative adjudication. Weighted selection must use a frozen/versioned pool and exact basis point boundaries, with stable draw/entitlement ID, no preview or reroll. A single atomic authorized draw should consume entitlement and commit actual grant and RNG receipt; if the pinned module interface cannot support conditional settlement atomically, design a durable committed draw entitlement/outcome and exact subsequent settlement with reconciliation, never treat an uncommitted preview as a result. Verify exact handler interface before implementing. Rebate requires atomic ledger settlement and checked acquisition basis. No change to upstream core without concrete deficiency and explicit release adoption. No campaign database or module has been deployed.

## 7. Acceptance gates before launch
Review approved mechanical specification, reward calibration, real reward entries with fully described effects, pool diversity/coverage, repeat handling, all grant schedules, mission lifecycle, milestones and exact evolution thresholds, inventory/assistance boundaries, then validate representative cases offline or isolated testing after authorization. Do not rerun upstream acceptance absent concrete deficiency.
- Early game: starting balance can fund ordinary shopping and financial independence; early cultivation can advance without fortunate reward; first draw yields a genuinely usable/meaningful possibility.
- Finance: personal purchase, corporate acquisition, capital transfer plus external expense, resale, refund after evolution, partial settlement, duplicate retry, large and fractional values. No double counting or artificial spend caps.
- Rewards: all rarity and family endpoints map correctly; all combinations populated; no silent exclusions, dead grants, forced activation or category tailoring; exact repeat/unique handling; independent draw receipts; verify large simulated distribution against expected tolerance without choosing seeds for desired outcomes. Small samples may naturally vary.
- Cadence: long and short authorized spans, missed reserve periods, batch claims, milestone uniqueness, unaccepted/declined missions, ordinary independent advancement; no admin time advances.
- Evolution: different progression paths qualify; no circular spend exploit masquerading as achievement; qualitative new capability, preserved old ownership and frozen terms, no retroactive rate changes; meaningful stage cadence with early, middle and far-horizon hypothetical scenarios.
- Narrative: sample reward draws across unrelated activities; spectacular rewards get real consequences, no forced counterbalance, mundane rewards useful, hidden martial world remains coherent; System remains loyal and does not dictate protagonist choices.
- Persistence: verify campaign-specific deterministic implementation, stale revisions, replay and interrupted settlement against pinned runtime; no invented successful commits. Isolated synthetic fixtures only, no actual campaign genesis.
- Final review: resolve all open decisions, owner approves governing mechanics, verify draft vs approved paths, no new infrastructure without separate authority. Passing representative tests reduces rework risk, not a promise of zero future revisions.
