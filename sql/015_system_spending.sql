-- Frozen direct consideration and immutable cash/XP adjustments.
CREATE TABLE tycoon.system_spend (
 purchase_id uuid PRIMARY KEY REFERENCES tycoon.settlement(id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 currency text NOT NULL,
 classification text NOT NULL CHECK(classification IN ('eligible','excluded','pending')),
 evidence text,
 rate text NOT NULL,
 reference_minor numeric NOT NULL CHECK(reference_minor>0 AND scale(reference_minor)=0)
);
CREATE TABLE tycoon.system_spend_adjustment (
 source_id uuid PRIMARY KEY REFERENCES tycoon.settlement(id),
 purchase_id uuid NOT NULL REFERENCES tycoon.system_spend(purchase_id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 xp_delta text NOT NULL,
 points_minted numeric NOT NULL CHECK(points_minted>=0 AND scale(points_minted)=0),
 before_state jsonb NOT NULL,
 after_state jsonb NOT NULL
);
CREATE TABLE tycoon.system_cash_event (
 source_id uuid PRIMARY KEY,
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 currency text NOT NULL,
 kind text NOT NULL CHECK(kind IN ('spending','daily')),
 tick bigint NOT NULL CHECK(tick>=0),
 gross_minor numeric NOT NULL CHECK(scale(gross_minor)=0),
 posted_minor numeric NOT NULL CHECK(scale(posted_minor)=0),
 debt_before numeric NOT NULL CHECK(debt_before>=0 AND scale(debt_before)=0),
 debt_after numeric NOT NULL CHECK(debt_after>=0 AND scale(debt_after)=0),
 settlement_id uuid UNIQUE REFERENCES tycoon.settlement(id),
 CHECK(debt_after=debt_before+posted_minor-gross_minor),
 CHECK((posted_minor=0)=(settlement_id IS NULL))
);
CREATE INDEX system_cash_event_actor ON tycoon.system_cash_event(actor_id,currency);
CREATE TABLE tycoon.system_evolution_unlock (
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 stage numeric NOT NULL CHECK(stage>0 AND scale(stage)=0),
 threshold_level numeric NOT NULL CHECK(threshold_level>=10 AND scale(threshold_level)=0),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 status text NOT NULL CHECK(status IN ('pending_adapter','available')),
 PRIMARY KEY(actor_id,stage)
);
REVOKE ALL ON tycoon.system_spend,tycoon.system_spend_adjustment,tycoon.system_cash_event,tycoon.system_evolution_unlock FROM PUBLIC;
