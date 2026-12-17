-- Exact elapsed System days, separate from local civil dates.
CREATE TABLE tycoon.system_day (
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 day_index bigint NOT NULL CHECK(day_index>0),
 tick bigint NOT NULL CHECK(tick>=0),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 level numeric NOT NULL CHECK(level>=1 AND scale(level)=0),
 evolution numeric NOT NULL CHECK(evolution>=0 AND scale(evolution)=0),
 dividend_minor numeric NOT NULL CHECK(dividend_minor>0 AND scale(dividend_minor)=0),
 points numeric NOT NULL CHECK(points>0 AND scale(points)=0),
 credit_id uuid NOT NULL UNIQUE REFERENCES tycoon.system_draw_credit(id),
 settlement_id uuid NOT NULL UNIQUE REFERENCES tycoon.settlement(id),
 PRIMARY KEY(actor_id,day_index)
);
CREATE INDEX system_day_request ON tycoon.system_day(request_id,day_index);
REVOKE ALL ON tycoon.system_day FROM PUBLIC;
