-- One authoritative economic title per physical award lot. Custody is not a
-- second title or valuation. Local transfer is whole-lot in this slice.
CREATE TABLE tycoon.system_physical_lot (
 asset_id text PRIMARY KEY REFERENCES tycoon.asset(id),
 credit_id uuid NOT NULL UNIQUE REFERENCES tycoon.system_award_specification(credit_id),
 quantity numeric NOT NULL CHECK(quantity>0 AND scale(quantity)=0),
 unit text NOT NULL,
 condition text NOT NULL,
 custody text NOT NULL CHECK(custody IN ('system','world')),
 location_id text,
 updated_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 CHECK((custody='system')=(location_id IS NULL))
);
CREATE TABLE tycoon.system_custody_event (
 request_id uuid PRIMARY KEY REFERENCES tycoon.operation(request_id),
 asset_id text NOT NULL REFERENCES tycoon.system_physical_lot(asset_id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 tick bigint NOT NULL CHECK(tick>=0),
 direction text NOT NULL CHECK(direction IN ('deposit','retrieve')),
 location_id text NOT NULL,
 evidence_id uuid NOT NULL UNIQUE REFERENCES tycoon.narrative_fact(fact_id)
);
REVOKE ALL ON tycoon.system_physical_lot,tycoon.system_custody_event FROM PUBLIC;
