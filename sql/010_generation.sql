-- Explicit v1 -> v2 schema migration. Run only under administrative control.
ALTER TABLE tycoon.campaign DROP CONSTRAINT campaign_schema_version_check;
ALTER TABLE tycoon.campaign ADD COLUMN generation_start_revision bigint NOT NULL DEFAULT 0
    CHECK(generation_start_revision>=0 AND generation_start_revision<=revision);
ALTER TABLE tycoon.campaign ADD COLUMN generation_start_tick bigint NOT NULL DEFAULT 0
    CHECK(generation_start_tick>=0 AND generation_start_tick<=tick);
UPDATE tycoon.campaign SET schema_version=2 WHERE schema_version=1;
ALTER TABLE tycoon.campaign ADD CONSTRAINT campaign_schema_version_check CHECK(schema_version=2);
CREATE TABLE tycoon.generation_transition (
 generation bigint PRIMARY KEY CHECK(generation>1),
 previous_generation bigint NOT NULL CHECK(previous_generation>0 AND generation>previous_generation),
 revision bigint NOT NULL CHECK(revision>=0),
 tick bigint NOT NULL CHECK(tick>=0),
 reason text NOT NULL CHECK(length(btrim(reason))>0),
 checkpoint_sha256 text NOT NULL CHECK(checkpoint_sha256 ~ '^[a-f0-9]{64}$')
);
REVOKE ALL ON tycoon.generation_transition FROM PUBLIC;
