-- Immutable specification, distinct from random selection and actual delivery.
CREATE TABLE tycoon.system_award_specification (
 credit_id uuid PRIMARY KEY REFERENCES tycoon.system_award(credit_id),
 request_id uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 tick bigint NOT NULL CHECK(tick>=0),
 specification jsonb NOT NULL,
 specification_digest text NOT NULL,
 delivery_status text NOT NULL CHECK(delivery_status IN ('delivered','pending_adapter')),
 delivery jsonb NOT NULL
);
CREATE INDEX system_award_spec_actor ON tycoon.system_award_specification(actor_id,tick,credit_id);
ALTER TABLE tycoon.system_cash_event DROP CONSTRAINT system_cash_event_kind_check;
ALTER TABLE tycoon.system_cash_event ADD CHECK(kind IN ('spending','daily','award'));
REVOKE ALL ON tycoon.system_award_specification FROM PUBLIC;
