-- Current scene anchor and indexed narrative threads. No mechanical duplicates.
CREATE TABLE tycoon.scene_anchor (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 location text NOT NULL,
 participants text[] NOT NULL,
 objective text NOT NULL,
 updated_request uuid NOT NULL REFERENCES tycoon.operation(request_id)
);
CREATE TABLE tycoon.narrative_thread (
 id text PRIMARY KEY,
 location text NOT NULL,
 entities text[] NOT NULL,
 summary text NOT NULL,
 visibility text NOT NULL CHECK(visibility IN ('gm','player')),
 status text NOT NULL CHECK(status IN ('open','closed')),
 updated_request uuid NOT NULL REFERENCES tycoon.operation(request_id)
);
CREATE INDEX narrative_thread_entities ON tycoon.narrative_thread USING gin(entities);
CREATE INDEX narrative_thread_location ON tycoon.narrative_thread(location,status);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
