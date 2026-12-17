-- Development only. Aggregate enterprise operations, not individual payroll or invoices.
CREATE TABLE tycoon.enterprise (
 id text PRIMARY KEY,
 cash_account text NOT NULL UNIQUE REFERENCES tycoon.account(id),
 market_account text NOT NULL REFERENCES tycoon.account(id),
 manager_id text NOT NULL, mandate_ref text NOT NULL,
 last_tick bigint NOT NULL CHECK(last_tick>=0),
 revenue_n numeric NOT NULL CHECK(revenue_n>=0 AND scale(revenue_n)=0),
 revenue_d numeric NOT NULL CHECK(revenue_d>0 AND scale(revenue_d)=0),
 cost_n numeric NOT NULL CHECK(cost_n>=0 AND scale(cost_n)=0),
 cost_d numeric NOT NULL CHECK(cost_d>0 AND scale(cost_d)=0),
 revenue_remainder text NOT NULL DEFAULT '0',
 cost_remainder text NOT NULL DEFAULT '0',
 distribution_n numeric NOT NULL CHECK(distribution_n>=0 AND scale(distribution_n)=0),
 distribution_d numeric NOT NULL CHECK(distribution_d>0 AND scale(distribution_d)=0),
 valuation_currency text, valuation_minor numeric, valuation_tick bigint, valuation_source text,
 CHECK((valuation_currency IS NULL AND valuation_minor IS NULL AND valuation_tick IS NULL AND valuation_source IS NULL)
 OR (valuation_currency IS NOT NULL AND valuation_minor IS NOT NULL AND valuation_minor>=0
 AND scale(valuation_minor)=0 AND valuation_tick IS NOT NULL AND valuation_tick>=0 AND valuation_source IS NOT NULL)),
 CHECK(distribution_n<=distribution_d), CHECK(cash_account<>market_account)
);
CREATE TABLE tycoon.equity (
 enterprise_id text NOT NULL REFERENCES tycoon.enterprise(id),
 holder_account text NOT NULL REFERENCES tycoon.account(id),
 share_n numeric NOT NULL CHECK(share_n>0 AND scale(share_n)=0),
 share_d numeric NOT NULL CHECK(share_d>0 AND scale(share_d)=0),
 CHECK(share_n<=share_d),
 PRIMARY KEY(enterprise_id,holder_account)
);
CREATE TABLE tycoon.enterprise_close (
 enterprise_id text NOT NULL REFERENCES tycoon.enterprise(id),
 start_tick bigint NOT NULL CHECK(start_tick>=0),
 end_tick bigint NOT NULL CHECK(end_tick>start_tick),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 revenue numeric NOT NULL CHECK(revenue>=0 AND scale(revenue)=0),
 costs numeric NOT NULL CHECK(costs>=0 AND scale(costs)=0),
 distributed numeric NOT NULL CHECK(distributed>=0 AND scale(distributed)=0),
 PRIMARY KEY(enterprise_id,end_tick)
);
CREATE INDEX enterprise_close_request ON tycoon.enterprise_close(request_id);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
