-- Migration owner only. One binding per explicitly provisioned database.
CREATE SCHEMA tycoon;
CREATE TABLE tycoon.campaign (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 campaign_id uuid NOT NULL UNIQUE,
 module_id text NOT NULL, module_version text NOT NULL,
 module_digest text NOT NULL CHECK(module_digest ~ '^[a-f0-9]{64}$'),
 engine_version text NOT NULL, schema_version integer NOT NULL CHECK(schema_version=1),
 generation bigint NOT NULL DEFAULT 1 CHECK(generation>0),
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 tick bigint NOT NULL DEFAULT 0 CHECK(tick>=0),
 verification_required uuid
);
CREATE TABLE tycoon.operation (
 request_id uuid PRIMARY KEY,
 generation bigint NOT NULL CHECK(generation>0),
 base_revision bigint NOT NULL CHECK(base_revision>=0),
 result_revision bigint NOT NULL CHECK(result_revision IN (base_revision,base_revision+1)),
 payload text NOT NULL, payload_hash text NOT NULL CHECK(payload_hash ~ '^[a-f0-9]{64}$'),
 receipt jsonb NOT NULL, verified boolean NOT NULL DEFAULT false
);
CREATE UNIQUE INDEX operation_changed_revision ON tycoon.operation(generation,result_revision)
 WHERE result_revision>base_revision;
ALTER TABLE tycoon.campaign ADD FOREIGN KEY(verification_required) REFERENCES tycoon.operation(request_id);
CREATE TABLE tycoon.narrative_fact (
 fact_id uuid PRIMARY KEY REFERENCES tycoon.operation(request_id),
 tick bigint NOT NULL CHECK(tick>=0),
 fact text NOT NULL CHECK(length(btrim(fact))>0),
 visibility text NOT NULL CHECK(visibility IN ('gm','player'))
);
REVOKE ALL ON SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
