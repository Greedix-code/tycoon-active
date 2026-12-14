-- Must follow smoke.sql in the same disposable database/psql session.
-- All benchmark entities/accounts/funding created through core operations.
CREATE TEMP TABLE fixture_enterprises (n integer PRIMARY KEY, owner uuid NOT NULL, company uuid NOT NULL, customer uuid NOT NULL, vendor uuid NOT NULL);
DO $$
DECLARE n integer; size integer; last_size integer:=0; actor uuid:=gen_random_uuid(); customer_owner uuid:=gen_random_uuid(); vendor_owner uuid:=gen_random_uuid(); issuer uuid:=gen_random_uuid(); rebate_source uuid:=gen_random_uuid(); rebate_target uuid:=gen_random_uuid(); owner uuid; company uuid; customer uuid; vendor uuid; period_id uuid; req jsonb; effects jsonb:='[]'; segments jsonb; result jsonb; response jsonb; compact_commit jsonb; compact_verify jsonb; started timestamptz; commit_ms numeric; verify_ms numeric; receipt_bytes integer; verify_bytes integer; aggregate jsonb; i uuid:=(SELECT id FROM rpg.installation);
BEGIN
 req:=pg_temp.request(jsonb_build_array(
 pg_temp.effect('entity.create',jsonb_build_object('id',actor,'type','tycoon.actor','label','fixture portfolio beneficiary','visibility','private')),
 pg_temp.effect('entity.create',jsonb_build_object('id',customer_owner,'type','tycoon.counterparty','label','fixture customer owner','visibility','private')),
 pg_temp.effect('entity.create',jsonb_build_object('id',vendor_owner,'type','tycoon.counterparty','label','fixture vendor owner','visibility','private')),
 pg_temp.effect('entity.create',jsonb_build_object('id',issuer,'type','tycoon.organization','label','fixture source','visibility','private')),
 pg_temp.effect('ledger.account',jsonb_build_object('id',rebate_source,'owner_id',issuer,'denomination','CR','label','fixture rebate source','nonnegative',false)),
 pg_temp.effect('ledger.account',jsonb_build_object('id',rebate_target,'owner_id',actor,'denomination','CR','label','fixture rebate target','nonnegative',true))
 ),ARRAY['entity.create','ledger.account']);
 PERFORM pg_temp.checked(req);
 FOREACH size IN ARRAY ARRAY[10,100,1000,10000] LOOP
  FOR n IN last_size+1..size LOOP
   owner:=gen_random_uuid(); company:=gen_random_uuid(); customer:=gen_random_uuid(); vendor:=gen_random_uuid();
   INSERT INTO fixture_enterprises VALUES(n,owner,company,customer,vendor);
   effects:=effects||jsonb_build_array(
    pg_temp.effect('entity.create',jsonb_build_object('id',owner,'type','tycoon.organization','label','synthetic enterprise','visibility','private')),
    pg_temp.effect('ledger.account',jsonb_build_object('id',company,'owner_id',owner,'denomination','CR','label','fixture operating','nonnegative',true)),
    pg_temp.effect('ledger.account',jsonb_build_object('id',customer,'owner_id',customer_owner,'denomination','CR','label','fixture revenue','nonnegative',false)),
    pg_temp.effect('ledger.account',jsonb_build_object('id',vendor,'owner_id',vendor_owner,'denomination','CR','label','fixture vendor','nonnegative',true)),
    pg_temp.effect('ledger.transfer',jsonb_build_object('id',gen_random_uuid(),'debit',customer,'credit',company,'amount','6000.00'))
   );
   IF jsonb_array_length(effects)>=1000 THEN
    PERFORM pg_temp.checked(pg_temp.request(effects,ARRAY['entity.create','ledger.account','ledger.transfer'])); effects:='[]';
   END IF;
  END LOOP;
  IF jsonb_array_length(effects)>0 THEN
   PERFORM pg_temp.checked(pg_temp.request(effects,ARRAY['entity.create','ledger.account','ledger.transfer'])); effects:='[]';
  END IF;
  last_size:=size;
  SELECT jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'owner_id',f.owner,'company',f.company,'customer',f.customer,'vendor',f.vendor,'controlled',true,'authorized',true,'immediate_id',NULL,'quote',jsonb_build_object('base','3000000','days','15','month_days','30','productivity','1','demand','1','expense_ratio','0.4','fixed_expense','0')) ORDER BY f.n) INTO segments FROM fixture_enterprises f WHERE f.n<=size;
  period_id:=gen_random_uuid();
  req:=pg_temp.request(jsonb_build_array(pg_temp.effect('record.create',jsonb_build_object('id',period_id,'type','tycoon.fixture_period','schema_version',1,'visibility','private','data',jsonb_build_object('period_key','fixture-'||size,'mandate','fixture-portfolio','currency','CR','rebate_source',rebate_source,'rebate_target',rebate_target,'segments',segments)))),ARRAY['record.create']);
  PERFORM pg_temp.checked(req);
  req:=pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.period',jsonb_build_object('period_id',period_id))),ARRAY['tycoon.period'],ARRAY['fixture-portfolio']);
  started:=clock_timestamp(); compact_commit:=tycoon.commit_period_compact(req); commit_ms:=round(extract(epoch FROM (clock_timestamp()-started))*1000,2);
  SELECT receipt INTO STRICT result FROM rpg.operations WHERE id=(req->>'request_id')::uuid;
  started:=clock_timestamp(); compact_verify:=tycoon.verify_period_compact(i,(req->>'request_id')::uuid,rpg.digest(req)); verify_ms:=round(extract(epoch FROM (clock_timestamp()-started))*1000,2);
  response:=rpg.verify(i,(req->>'request_id')::uuid,rpg.digest(req));
  PERFORM rpg.require(compact_commit->>'status'='committed' AND compact_verify->>'status'='verified' AND compact_commit->>'full_receipt_digest'=rpg.digest(result) AND compact_verify->>'full_verification_digest'=rpg.digest(response) AND compact_commit->>'module_checks_digest'=compact_verify->>'module_checks_digest' AND compact_commit->>'effect_hash'=compact_verify->>'effect_hash' AND octet_length(compact_commit::text)<32768 AND octet_length(compact_verify::text)<32768,'compact transport mismatch or size');
  PERFORM rpg.require(result->>'status'='committed' AND response->>'status'='verified','portfolio commit/verify');
  aggregate:=result#>'{effects,0,result}';
  PERFORM rpg.require((aggregate->>'segments')::integer=size AND (aggregate->>'revenue_minor')::numeric=1500000::numeric*size AND (aggregate->>'expense_minor')::numeric=600000::numeric*size AND (aggregate->>'profit_minor')::numeric=900000::numeric*size AND (aggregate->>'rebate_minor')::numeric=1200000::numeric*size,'portfolio totals mismatch');
  PERFORM rpg.require((SELECT count(*) FROM rpg_ledger.transfers WHERE operation_id=(req->>'request_id')::uuid)=2*size+1,'portfolio transfer cardinality');
  PERFORM rpg.require(rpg.commit(req)=result AND tycoon.commit_period_compact(req)=compact_commit,'portfolio replay mismatch');
  PERFORM pg_temp.rejected(pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.period',jsonb_build_object('period_id',period_id))),ARRAY['tycoon.period'],ARRAY['fixture-portfolio']));
  receipt_bytes:=octet_length(result::text); verify_bytes:=octet_length(response::text);
  RAISE NOTICE 'portfolio compact rows=% commit_ms=% verify_ms=% full_receipt_bytes=% full_verify_bytes=% compact_receipt_bytes=% compact_verify_bytes=% verified',size,commit_ms,verify_ms,receipt_bytes,verify_bytes,octet_length(compact_commit::text),octet_length(compact_verify::text);
 END LOOP;
END $$;
