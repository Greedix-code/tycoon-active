-- Daily sign-ins and known store acquisitions; never an advance-time side effect.
CREATE TABLE tycoon.system_sign_in (
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 day_index bigint NOT NULL CHECK(day_index>=0),
 tick bigint NOT NULL CHECK(tick>=0),
 request_id uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 credit_id uuid NOT NULL UNIQUE REFERENCES tycoon.system_draw_credit(id),
 retained boolean NOT NULL,
 PRIMARY KEY(actor_id,day_index)
);
CREATE TABLE tycoon.system_store_purchase (
 request_id uuid PRIMARY KEY REFERENCES tycoon.operation(request_id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 tick bigint NOT NULL CHECK(tick>=0),
 item text NOT NULL,
 quantity numeric NOT NULL CHECK(quantity>0 AND scale(quantity)=0),
 unit_price numeric NOT NULL CHECK(unit_price>0 AND scale(unit_price)=0),
 total_points numeric NOT NULL CHECK(total_points=quantity*unit_price),
 attribute_id text
);
CREATE INDEX system_store_actor ON tycoon.system_store_purchase(actor_id);
REVOKE ALL ON tycoon.system_sign_in,tycoon.system_store_purchase FROM PUBLIC;
