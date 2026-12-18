-- Recurring contractual obligations; ordinary settlements remain the cash authority.
CREATE TABLE tycoon.obligation (
 id text PRIMARY KEY,
 payer text NOT NULL REFERENCES tycoon.account(id),
 recipient text NOT NULL REFERENCES tycoon.account(id),
 currency text NOT NULL,
 amount_minor numeric NOT NULL CHECK(amount_minor>0 AND scale(amount_minor)=0),
 interval_ticks bigint NOT NULL CHECK(interval_ticks>0),
 terms text NOT NULL,
 created_tick bigint NOT NULL CHECK(created_tick>=0),
 last_tick bigint NOT NULL CHECK(last_tick>=created_tick),
 remainder text NOT NULL DEFAULT '0',
 arrears numeric NOT NULL DEFAULT 0 CHECK(arrears>=0 AND scale(arrears)=0),
 active boolean NOT NULL DEFAULT true,
 created_request uuid NOT NULL REFERENCES tycoon.operation(request_id),
 ended_request uuid REFERENCES tycoon.operation(request_id),
 CHECK(payer<>recipient), CHECK(active OR ended_request IS NOT NULL),
 FOREIGN KEY(payer,currency) REFERENCES tycoon.account(id,currency),
 FOREIGN KEY(recipient,currency) REFERENCES tycoon.account(id,currency)
);
CREATE TABLE tycoon.obligation_close (
 obligation_id text NOT NULL REFERENCES tycoon.obligation(id),
 start_tick bigint NOT NULL CHECK(start_tick>=0),
 end_tick bigint NOT NULL CHECK(end_tick>=start_tick),
 request_id uuid NOT NULL REFERENCES tycoon.operation(request_id),
 charge_minor numeric NOT NULL CHECK(charge_minor>=0 AND scale(charge_minor)=0),
 paid_minor numeric NOT NULL CHECK(paid_minor>=0 AND scale(paid_minor)=0),
 arrears_before_minor numeric NOT NULL CHECK(arrears_before_minor>=0 AND scale(arrears_before_minor)=0),
 arrears_after_minor numeric NOT NULL CHECK(arrears_after_minor>=0 AND scale(arrears_after_minor)=0),
 remainder text NOT NULL,
 final boolean NOT NULL DEFAULT false,
 PRIMARY KEY(obligation_id,end_tick),
 CHECK(arrears_before_minor+charge_minor=paid_minor+arrears_after_minor)
);
CREATE INDEX obligation_close_request ON tycoon.obligation_close(request_id);
REVOKE ALL ON tycoon.obligation,tycoon.obligation_close FROM PUBLIC;
