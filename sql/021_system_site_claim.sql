-- Location discovery and claim are independent, source-linked operations.
CREATE TABLE tycoon.system_site_encounter (
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 site_id text NOT NULL CHECK(length(btrim(site_id))>0),
 name text NOT NULL CHECK(length(btrim(name))>0),
 location_id text NOT NULL CHECK(length(btrim(location_id))>0),
 significance text NOT NULL CHECK(significance IN ('meaningful','epochal')),
 significance_basis text NOT NULL CHECK(length(btrim(significance_basis))>0),
 evidence_id uuid NOT NULL UNIQUE REFERENCES tycoon.narrative_fact(fact_id),
 discovered_request uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 discovered_tick bigint NOT NULL CHECK(discovered_tick>=0),
 PRIMARY KEY(actor_id,site_id)
);
CREATE TABLE tycoon.system_site_claim (
 actor_id text NOT NULL,
 site_id text NOT NULL,
 request_id uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 tick bigint NOT NULL CHECK(tick>=0),
 credit_id uuid NOT NULL UNIQUE REFERENCES tycoon.system_draw_credit(id),
 retained boolean NOT NULL,
 PRIMARY KEY(actor_id,site_id),
 FOREIGN KEY(actor_id,site_id) REFERENCES tycoon.system_site_encounter(actor_id,site_id)
);
REVOKE ALL ON tycoon.system_site_encounter,tycoon.system_site_claim FROM PUBLIC;
