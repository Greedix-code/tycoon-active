-- Independent earned progression and accepted objective completion.
ALTER TABLE tycoon.system_offer DROP CONSTRAINT system_offer_status_check;
ALTER TABLE tycoon.system_offer ADD CHECK(status IN ('offered','active','declined','completed'));
ALTER TABLE tycoon.system_offer ADD COLUMN completed_request uuid REFERENCES tycoon.operation(request_id);
ALTER TABLE tycoon.system_offer ADD CHECK((status='completed')=(completed_request IS NOT NULL));
CREATE UNIQUE INDEX system_offer_predicate_unique ON tycoon.system_offer(actor_id,kind,predicate);
CREATE TABLE tycoon.system_earned_xp (
 id uuid PRIMARY KEY,
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 track text NOT NULL CHECK(track IN ('mastery','mission','opportunity')),
 event_key text NOT NULL,
 source_id uuid NOT NULL REFERENCES tycoon.progression_application(source_id),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 ordinal integer NOT NULL CHECK(ordinal>=0),
 tick bigint NOT NULL CHECK(tick>=0),
 xp_delta integer NOT NULL CHECK(xp_delta>=0),
 points_minted numeric NOT NULL CHECK(points_minted>=0 AND scale(points_minted)=0),
 before_state jsonb NOT NULL,
 after_state jsonb NOT NULL,
 offer_id uuid UNIQUE REFERENCES tycoon.system_offer(id),
 UNIQUE(actor_id,track,event_key),
 UNIQUE(request_id,ordinal),
 CHECK((track='mastery')=(offer_id IS NULL))
);
CREATE INDEX system_earned_actor ON tycoon.system_earned_xp(actor_id);
REVOKE ALL ON tycoon.system_earned_xp FROM PUBLIC;
