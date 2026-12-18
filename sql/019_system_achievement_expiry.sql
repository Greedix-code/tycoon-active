-- Achievement and deadline lifecycle additions for the disposable schema.
ALTER TABLE tycoon.system_earned_xp DROP CONSTRAINT system_earned_xp_track_check;
ALTER TABLE tycoon.system_earned_xp ADD CHECK(track IN ('mastery','mission','opportunity','achievement'));
DO $$
DECLARE c text;
BEGIN
 SELECT conname INTO STRICT c FROM pg_constraint
 WHERE conrelid='tycoon.system_earned_xp'::regclass AND contype='c'
 AND pg_get_constraintdef(oid) LIKE '%offer_id IS NULL%';
 EXECUTE format('ALTER TABLE tycoon.system_earned_xp DROP CONSTRAINT %I',c);
 SELECT conname INTO STRICT c FROM pg_constraint
 WHERE conrelid='tycoon.system_offer'::regclass AND contype='c'
 AND pg_get_constraintdef(oid) LIKE '%decided_request IS NULL%';
 EXECUTE format('ALTER TABLE tycoon.system_offer DROP CONSTRAINT %I',c);
END $$;
ALTER TABLE tycoon.system_earned_xp ADD CHECK((track IN ('mastery','achievement'))=(offer_id IS NULL));
ALTER TABLE tycoon.system_offer DROP CONSTRAINT system_offer_status_check;
ALTER TABLE tycoon.system_offer ADD CHECK(status IN ('offered','active','declined','completed','expired'));
ALTER TABLE tycoon.system_offer ADD COLUMN expired_request uuid REFERENCES tycoon.operation(request_id);
ALTER TABLE tycoon.system_offer ADD COLUMN expired_tick bigint;
ALTER TABLE tycoon.system_offer ADD CHECK(
 (status='offered' AND decided_request IS NULL)
 OR (status IN ('active','declined','completed') AND decided_request IS NOT NULL)
 OR status='expired');
ALTER TABLE tycoon.system_offer ADD CHECK(
 (status='expired' AND expired_request IS NOT NULL AND expired_tick IS NOT NULL
  AND deadline_tick IS NOT NULL AND expired_tick>deadline_tick)
 OR (status<>'expired' AND expired_request IS NULL AND expired_tick IS NULL));
