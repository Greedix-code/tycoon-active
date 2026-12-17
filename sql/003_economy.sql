-- Development schema; explicit initialization by migration owner.
CREATE TABLE tycoon.account (
 id text PRIMARY KEY, owner_id text NOT NULL, control_id text NOT NULL,
 currency text NOT NULL, kind text NOT NULL CHECK(kind IN ('ordinary','issuance')),
 balance numeric NOT NULL DEFAULT 0 CHECK(scale(balance)=0),
 CHECK(kind='issuance' OR balance>=0),
 UNIQUE(id,currency)
);
CREATE TABLE tycoon.asset (
 id text PRIMARY KEY, owner_id text NOT NULL, name text NOT NULL,
 category text NOT NULL, valuation_currency text, valuation_minor numeric,
 valuation_tick bigint CHECK(valuation_tick>=0), valuation_source text,
 CHECK((valuation_currency IS NULL AND valuation_minor IS NULL AND valuation_tick IS NULL AND valuation_source IS NULL)
 OR (valuation_currency IS NOT NULL AND valuation_minor IS NOT NULL AND valuation_minor>=0
 AND scale(valuation_minor)=0 AND valuation_tick IS NOT NULL AND valuation_source IS NOT NULL))
);
CREATE TABLE tycoon.settlement (
 id uuid PRIMARY KEY, request_id uuid REFERENCES tycoon.operation(request_id),
 kind text NOT NULL CHECK(kind IN ('opening','purchase','transfer','refund','enterprise','system_credit','system_debit')),
 currency text NOT NULL, payer text NOT NULL, recipient text NOT NULL,
 amount numeric NOT NULL CHECK(amount>0 AND scale(amount)=0),
 purpose text NOT NULL, tick bigint NOT NULL CHECK(tick>=0),
 asset_id text REFERENCES tycoon.asset(id),
 original_id uuid REFERENCES tycoon.settlement(id),
 external boolean NOT NULL,
 CHECK(payer<>recipient),
 CHECK((kind='opening')=(request_id IS NULL)),
 CHECK((kind='refund')=(original_id IS NOT NULL)),
 CHECK(asset_id IS NULL OR kind IN ('purchase','refund')),
 FOREIGN KEY(payer,currency) REFERENCES tycoon.account(id,currency),
 FOREIGN KEY(recipient,currency) REFERENCES tycoon.account(id,currency)
);
CREATE TABLE tycoon.posting (
 settlement_id uuid NOT NULL REFERENCES tycoon.settlement(id),
 account_id text NOT NULL REFERENCES tycoon.account(id),
 delta numeric NOT NULL CHECK(delta<>0 AND scale(delta)=0),
 PRIMARY KEY(settlement_id,account_id)
);
CREATE INDEX settlement_request ON tycoon.settlement(request_id);
CREATE INDEX refund_original ON tycoon.settlement(original_id) WHERE original_id IS NOT NULL;
CREATE INDEX settlement_asset ON tycoon.settlement(asset_id) WHERE asset_id IS NOT NULL;
CREATE INDEX asset_owner ON tycoon.asset(owner_id);
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
