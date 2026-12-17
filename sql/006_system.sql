-- Private campaign RNG and source-linked System entitlements.
CREATE TABLE tycoon.rng_seed (
 campaign_id uuid PRIMARY KEY REFERENCES tycoon.campaign(campaign_id) ON DELETE CASCADE,
 algorithm text NOT NULL CHECK(algorithm='hmac-sha256-v1'),
 seed bytea NOT NULL CHECK(octet_length(seed)=32)
);
CREATE TABLE tycoon.rng_stream (
 stream text PRIMARY KEY,
 next_counter bigint NOT NULL CHECK(next_counter>=0)
);
CREATE TABLE tycoon.rng_draw (
 draw_id uuid PRIMARY KEY,
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 stream text NOT NULL REFERENCES tycoon.rng_stream(stream),
 counter bigint NOT NULL CHECK(counter>=0),
 purpose text NOT NULL,
 choices jsonb NOT NULL,
 selected text NOT NULL,
 UNIQUE(stream,counter)
);
CREATE INDEX rng_draw_request ON tycoon.rng_draw(request_id);
CREATE TABLE tycoon.reward (
 id uuid PRIMARY KEY,
 rule_id text NOT NULL,
 source_id uuid NOT NULL REFERENCES tycoon.progression_application(source_id),
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 selected_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 selected_tick bigint NOT NULL CHECK(selected_tick>=0),
 outcome_id text NOT NULL,
 effect_id text,
 constraints jsonb,
 specification jsonb,
 specified_request uuid UNIQUE REFERENCES tycoon.operation(request_id),
 status text NOT NULL CHECK(status IN ('pending_activation','pending_specification','delivered')),
 delivered_request uuid REFERENCES tycoon.operation(request_id),
 UNIQUE(rule_id,source_id),
 CHECK((status='delivered')=(delivered_request IS NOT NULL)),
 CHECK(status='pending_specification' OR effect_id IS NOT NULL),
 CHECK((specification IS NULL)=(specified_request IS NULL))
);
CREATE INDEX reward_actor ON tycoon.reward(actor_id,selected_tick,id);
CREATE INDEX reward_selected_request ON tycoon.reward(selected_request);
-- Frozen original entitlement and source-linked monetary adjustments.
CREATE TABLE tycoon.spending_benefit (
 purchase_id uuid PRIMARY KEY REFERENCES tycoon.settlement(id),
 rule_id text NOT NULL,
 issuer text NOT NULL REFERENCES tycoon.account(id),
 rate text NOT NULL,
 initial_minor numeric NOT NULL CHECK(initial_minor>=0 AND scale(initial_minor)=0)
);
CREATE TABLE tycoon.benefit_adjustment (
 source_id uuid PRIMARY KEY REFERENCES tycoon.settlement(id),
 purchase_id uuid NOT NULL REFERENCES tycoon.spending_benefit(purchase_id),
 amount_minor numeric NOT NULL CHECK(scale(amount_minor)=0),
 benefit_settlement uuid UNIQUE REFERENCES tycoon.settlement(id),
 CHECK((amount_minor=0)=(benefit_settlement IS NULL))
);
CREATE INDEX benefit_adjustment_purchase ON tycoon.benefit_adjustment(purchase_id);
-- One-time configured missions and achievements. Evidence is actual progression.
CREATE TABLE tycoon.milestone (
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 rule_id text NOT NULL,
 kind text NOT NULL CHECK(kind IN ('mission','achievement')),
 status text NOT NULL CHECK(status IN ('offered','active','declined','completed')),
 progress bigint NOT NULL CHECK(progress>=0),
 updated_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 reward_source uuid UNIQUE REFERENCES tycoon.progression_application(source_id),
 PRIMARY KEY(actor_id,rule_id),
 CHECK((status='completed')=(reward_source IS NOT NULL))
);
CREATE TABLE tycoon.milestone_evidence (
 actor_id text NOT NULL,
 rule_id text NOT NULL,
 source_id uuid NOT NULL REFERENCES tycoon.progression_application(source_id),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 PRIMARY KEY(actor_id,rule_id,source_id),
 FOREIGN KEY(actor_id,rule_id) REFERENCES tycoon.milestone(actor_id,rule_id)
);
CREATE INDEX milestone_evidence_request ON tycoon.milestone_evidence(request_id);
-- Evolution derives points from completed milestones, without a parallel point balance.
CREATE TABLE tycoon.system_evolution (
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 stage_id text NOT NULL,
 source_id uuid NOT NULL UNIQUE REFERENCES tycoon.progression_application(source_id),
 milestone_source uuid NOT NULL REFERENCES tycoon.milestone(reward_source),
 unlocked_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 unlocked_tick bigint NOT NULL CHECK(unlocked_tick>=0),
 points bigint NOT NULL CHECK(points>0),
 PRIMARY KEY(actor_id,stage_id)
);
CREATE INDEX system_evolution_request ON tycoon.system_evolution(unlocked_request);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
