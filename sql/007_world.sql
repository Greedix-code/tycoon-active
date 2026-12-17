-- Sparse world state: only relevant actors, agendas, beliefs and tensions.
CREATE TABLE tycoon.world_agenda (
 id text PRIMARY KEY,
 actor_id text NOT NULL,
 profile text NOT NULL,
 progress bigint NOT NULL DEFAULT 0 CHECK(progress>=0)
);
CREATE TABLE tycoon.actor_belief (
 actor_id text NOT NULL,
 fact_id text NOT NULL,
 belief text NOT NULL,
 provenance text NOT NULL,
 PRIMARY KEY(actor_id,fact_id)
);
CREATE TABLE tycoon.world_tension (
 id text PRIMARY KEY,
 actor_id text NOT NULL,
 target_id text NOT NULL,
 profile text NOT NULL,
 grievance bigint NOT NULL CHECK(grievance>=0),
 stage bigint NOT NULL CHECK(stage>=0),
 last_check bigint CHECK(last_check>=0),
 CHECK(actor_id<>target_id)
);
CREATE TABLE tycoon.world_check (
 id uuid PRIMARY KEY,
 tension_id text NOT NULL REFERENCES tycoon.world_tension(id),
 tick bigint NOT NULL CHECK(tick>=0),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 inputs jsonb NOT NULL,
 outcome text NOT NULL,
 stage_after bigint NOT NULL CHECK(stage_after>=0),
 directive jsonb,
 manifestation text,
 resolved_request uuid UNIQUE REFERENCES tycoon.operation(request_id),
 UNIQUE(tension_id,tick),
 CHECK((manifestation IS NULL)=(resolved_request IS NULL)),
 CHECK(resolved_request IS NULL OR directive IS NOT NULL)
);
CREATE UNIQUE INDEX world_pending_directive ON tycoon.world_check(tension_id)
 WHERE directive IS NOT NULL AND resolved_request IS NULL;
CREATE INDEX world_check_request ON tycoon.world_check(request_id);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
