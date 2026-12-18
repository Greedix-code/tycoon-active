-- Known resource stock is prospectively specified, not a lottery.
CREATE TABLE tycoon.system_resource_offer (
 id text PRIMARY KEY,
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 request_id uuid NOT NULL UNIQUE REFERENCES tycoon.operation(request_id),
 tick bigint NOT NULL CHECK(tick>=0),
 name text NOT NULL,
 rarity text NOT NULL,
 unit text NOT NULL,
 skill_id text NOT NULL,
 points_per_unit text NOT NULL,
 condition text NOT NULL,
 requirements text NOT NULL,
 unique_item boolean NOT NULL,
 unit_price numeric NOT NULL CHECK(unit_price>0 AND scale(unit_price)=0),
 terms_digest text NOT NULL
);
ALTER TABLE tycoon.system_physical_lot ALTER COLUMN credit_id DROP NOT NULL;
ALTER TABLE tycoon.system_physical_lot ADD COLUMN store_request uuid UNIQUE REFERENCES tycoon.system_store_purchase(request_id);
ALTER TABLE tycoon.system_physical_lot ADD CHECK((credit_id IS NULL)<>(store_request IS NULL));
ALTER TABLE tycoon.system_physical_lot DROP CONSTRAINT system_physical_lot_quantity_check;
ALTER TABLE tycoon.system_physical_lot ADD CHECK(quantity>=0 AND scale(quantity)=0);
ALTER TABLE tycoon.system_physical_lot DROP CONSTRAINT system_physical_lot_custody_check;
ALTER TABLE tycoon.system_physical_lot ADD CHECK(custody IN ('system','world','consumed'));
DO $$
DECLARE c text;
BEGIN
 SELECT conname INTO STRICT c FROM pg_constraint
 WHERE conrelid='tycoon.system_physical_lot'::regclass AND contype='c'
 AND pg_get_constraintdef(oid) LIKE '%location_id IS NULL%';
 EXECUTE format('ALTER TABLE tycoon.system_physical_lot DROP CONSTRAINT %I',c);
END $$;
ALTER TABLE tycoon.system_physical_lot ADD CHECK((custody<>'world')=(location_id IS NULL));
ALTER TABLE tycoon.system_physical_lot ADD CHECK((custody='consumed')=(quantity=0));
CREATE TABLE tycoon.system_resource_use (
 request_id uuid PRIMARY KEY REFERENCES tycoon.operation(request_id),
 actor_id text NOT NULL REFERENCES tycoon.system_host(actor_id),
 asset_id text NOT NULL REFERENCES tycoon.system_physical_lot(asset_id),
 evidence_id uuid NOT NULL UNIQUE REFERENCES tycoon.narrative_fact(fact_id),
 tick bigint NOT NULL CHECK(tick>=0),
 quantity numeric NOT NULL CHECK(quantity>0 AND scale(quantity)=0),
 before_quantity numeric NOT NULL CHECK(before_quantity>=quantity AND scale(before_quantity)=0),
 skill_id text NOT NULL,
 points_delta text NOT NULL,
 before_digest text NOT NULL,
 after_digest text NOT NULL
);
REVOKE ALL ON tycoon.system_resource_offer,tycoon.system_resource_use FROM PUBLIC;
