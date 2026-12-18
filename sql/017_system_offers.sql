-- Checks are not offers or benefits. Each elapsed day has two independent
-- decisions; positive decisions reserve contextual specification authority.
CREATE TABLE tycoon.system_offer_check (
 id uuid PRIMARY KEY,
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 day_index bigint NOT NULL CHECK(day_index>0),
 tick bigint NOT NULL CHECK(tick>=0),
 kind text NOT NULL CHECK(kind IN ('mission','opportunity')),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 selected boolean NOT NULL,
 forced boolean NOT NULL CHECK(NOT forced OR kind='mission'),
 candidate boolean NOT NULL CHECK(candidate=(selected OR forced)),
 UNIQUE(actor_id,day_index,kind),
 FOREIGN KEY(actor_id,day_index) REFERENCES tycoon.system_day(actor_id,day_index)
);
CREATE TABLE tycoon.system_offer (
 id uuid PRIMARY KEY REFERENCES tycoon.system_offer_check(id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 kind text NOT NULL CHECK(kind IN ('mission','opportunity')),
 objective_key text NOT NULL,
 objective text NOT NULL,
 rank text NOT NULL,
 predicate jsonb NOT NULL,
 deadline_tick bigint,
 offered_tick bigint NOT NULL CHECK(offered_tick>=0),
 offered_request uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 reward_class text NOT NULL CHECK(reward_class IN ('standard','premium','supreme')),
 reward_quantity integer NOT NULL CHECK(reward_quantity>0),
 status text NOT NULL CHECK(status IN ('offered','active','declined')),
 decided_request uuid UNIQUE REFERENCES tycoon.operation(request_id),
 CHECK(deadline_tick IS NULL OR deadline_tick>offered_tick),
 CHECK((status='offered')=(decided_request IS NULL)),
 UNIQUE(actor_id,kind,objective_key)
);
CREATE INDEX system_offer_candidate ON tycoon.system_offer_check(actor_id,candidate,tick);
REVOKE ALL ON tycoon.system_offer_check,tycoon.system_offer FROM PUBLIC;
