-- Claim-time selection is distinct from owned credit and actual delivery.
CREATE TABLE tycoon.system_award (
 credit_id uuid PRIMARY KEY REFERENCES tycoon.system_draw_credit(id),
 selected_request uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 selected_tick bigint NOT NULL CHECK(selected_tick>=0),
 generator_version text NOT NULL,
 luck text NOT NULL,
 theme text NOT NULL,
 category text NOT NULL,
 rarity text NOT NULL,
 attribute_id text,
 magnitude text,
 status text NOT NULL CHECK(status IN ('pending_specification','delivered')),
 CHECK((attribute_id IS NULL)=(magnitude IS NULL)),
 CHECK((status='delivered')=(attribute_id IS NOT NULL))
);
CREATE INDEX system_award_status ON tycoon.system_award(status,selected_tick,credit_id);
REVOKE ALL ON tycoon.system_award FROM PUBLIC;
