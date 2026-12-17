-- Character state is authoritative here, not in System reward records.
CREATE TABLE tycoon.character (
 id text PRIMARY KEY, name text NOT NULL
);
CREATE TABLE tycoon.character_value (
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 definition_id text NOT NULL, value text NOT NULL,
 PRIMARY KEY(actor_id,definition_id)
);
CREATE TABLE tycoon.progression_application (
 source_id uuid PRIMARY KEY,
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 effect_id text NOT NULL, tick bigint NOT NULL CHECK(tick>=0)
);
CREATE TABLE tycoon.character_modifier (
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 definition_id text NOT NULL, slot text NOT NULL,
 amount text NOT NULL, expires_tick bigint NOT NULL CHECK(expires_tick>=0),
 source_id uuid NOT NULL REFERENCES tycoon.progression_application(source_id),
 PRIMARY KEY(actor_id,definition_id,slot)
);
CREATE TABLE tycoon.character_grant (
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 definition_id text NOT NULL,
 source_id uuid NOT NULL REFERENCES tycoon.progression_application(source_id),
 PRIMARY KEY(actor_id,definition_id)
);
-- Authorized activity definitions are bound when an activity is established.
CREATE TABLE tycoon.activity_progression (
 activity_id text PRIMARY KEY REFERENCES tycoon.activity(id),
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 effect_id text NOT NULL
);
CREATE TABLE tycoon.continuous_progression (
 activity_id text PRIMARY KEY REFERENCES tycoon.activity(id),
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 method_id text NOT NULL
);
CREATE TABLE tycoon.breakthrough (
 actor_id text NOT NULL REFERENCES tycoon.character(id),
 rule_id text NOT NULL,
 source_id uuid NOT NULL UNIQUE,
 offered_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 offered_tick bigint NOT NULL CHECK(offered_tick>=0),
 resolved_request uuid UNIQUE REFERENCES tycoon.operation(request_id),
 status text NOT NULL CHECK(status IN ('offered','accepted','declined')),
 PRIMARY KEY(actor_id,rule_id),
 CHECK((status='offered')=(resolved_request IS NULL))
);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
