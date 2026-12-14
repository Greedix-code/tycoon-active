-- Test-only scenario checkpoints. Fixture setup assertions are reused, not new acceptance items.
CREATE FUNCTION pg_temp.measured(label text,q jsonb,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE f rpg.installation%ROWTYPE; loaded jsonb; receipt jsonb; verified jsonb; a timestamptz;b timestamptz;c timestamptz;d timestamptz;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation;
 a:=clock_timestamp();loaded:=tycoon.read_gm(f.id,f.revision,f.context_epoch,f.config_digest,ids,NULL,10);
 b:=clock_timestamp();receipt:=rpg.commit(q);
 c:=clock_timestamp();verified:=rpg.verify(f.id,(q->>'request_id')::uuid,rpg.digest(q));
 d:=clock_timestamp();
 PERFORM rpg.require(receipt->>'status'='committed' AND verified->>'status'='verified' AND (SELECT revision FROM rpg.installation)=f.revision+1,'scenario load/commit/verify');
 RAISE NOTICE 'T23 %: three SQL interface invocations; load/commit/verify ms=%/%/%; load/request/receipt/verify bytes=%/%/%/%',label,round(extract(epoch FROM b-a)*1000,2),round(extract(epoch FROM c-b)*1000,2),round(extract(epoch FROM d-c)*1000,2),octet_length(loaded::text),octet_length(q::text),octet_length(receipt::text),octet_length(verified::text);
 RETURN receipt;
END $$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);personal uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');seller uuid;credit uuid;pay uuid:=gen_random_uuid();q jsonb;r jsonb;f rpg.installation%ROWTYPE;v jsonb;old_balance numeric;old_debt numeric;old_draws bigint;
BEGIN
 SELECT a.id INTO STRICT seller FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' LIMIT 1;
 SELECT e.id INTO STRICT credit FROM tycoon.entitlement e WHERE NOT EXISTS(SELECT 1 FROM tycoon.reward_grant g WHERE g.credit_id=e.id) ORDER BY e.tick,e.id LIMIT 1;
 old_balance:=tycoon.balance(personal);old_debt:=tycoon.debt('CR');old_draws:=(SELECT count(*) FROM rpg.draws);
 BEGIN
  q:=pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(pay,gen_random_uuid(),p,p,'',personal,seller,'1','external'),t)||jsonb_build_array(pg_temp.at_effect('tycoon.draw',jsonb_build_object('credit_id',credit),t)),ARRAY['record.create','event.emit','tycoon.payment','tycoon.draw'],t);
  r:=pg_temp.measured('early purchase + voluntary reward',q,ARRAY[]::uuid[]);
  PERFORM rpg.require(tycoon.balance(personal)=old_balance-1+greatest(0,2-old_debt) AND EXISTS(SELECT 1 FROM tycoon.finance WHERE id=pay AND eligible AND gross_rebate=2) AND EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE credit_id=credit) AND (SELECT count(*) FROM rpg.draws)=old_draws+3 AND (SELECT tick FROM rpg.installation)=t,'early real purchase and genuine reward in one request');
  SELECT * INTO STRICT f FROM rpg.installation;v:=tycoon.read_monitor(f.id,f.revision,f.context_epoch,f.config_digest);
  PERFORM rpg.require(v->>'status'='initialized' AND (SELECT count(*) FROM jsonb_object_keys(v->'attributes'))=9 AND NOT(v?'config_digest') AND NOT(v?'world_threads'),'early safe status');
  RAISE NOTICE 'T23 early integrated assertions passed; safe status bytes=%',octet_length(v::text);
  RAISE EXCEPTION 'discard scenario branch' USING ERRCODE='PZ023';
 EXCEPTION WHEN SQLSTATE 'PZ023' THEN NULL;
 END;
END $$;
