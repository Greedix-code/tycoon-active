DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);personal uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');corp uuid;business uuid;seller uuid;manager uuid:=gen_random_uuid();mandate uuid:=gen_random_uuid();pay uuid:=gen_random_uuid();q jsonb;r jsonb;f rpg.installation%ROWTYPE;v jsonb;old_balance numeric;old_company numeric;old_debt numeric;world_count bigint;
BEGIN
 SELECT a.owner_id,a.id INTO STRICT corp,business FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.organization' AND a.denomination='CR' AND a.nonnegative AND tycoon.is_controlled(a.owner_id,p) AND tycoon.available(a.id)>=1 ORDER BY tycoon.available(a.id) DESC LIMIT 1;
 SELECT a.id INTO STRICT seller FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' LIMIT 1;
 old_balance:=tycoon.balance(personal);old_company:=tycoon.balance(business);old_debt:=tycoon.debt('CR');world_count:=(SELECT count(*) FROM tycoon.world_outcome);
 BEGIN
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.entity(manager,'tycoon.actor'),pg_temp.record(mandate,'tycoon.mandate',manager,jsonb_build_object('principal',p,'scope',jsonb_build_object('actions',jsonb_build_array('tycoon.payment'),'accounts',jsonb_build_array(business),'delegator',p),'reserved','[]'::jsonb,'parent','','effective_tick',t::text,'revoked_tick',''))),t),ARRAY['entity.create','record.create'],t));
  q:=jsonb_set(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(pay,gen_random_uuid(),corp,manager,mandate::text,business,seller,'1','external'),t),ARRAY['event.emit','record.create','tycoon.payment'],t),'{authorization,mandates}',jsonb_build_array(mandate));
  r:=pg_temp.measured('middle delegated purchase',q,ARRAY[mandate]);
  PERFORM rpg.require(tycoon.balance(business)=old_company-1 AND tycoon.balance(personal)=old_balance+greatest(0,2-old_debt) AND EXISTS(SELECT 1 FROM tycoon.finance WHERE id=pay AND eligible AND gross_rebate=2) AND (SELECT count(*) FROM tycoon.world_outcome)=world_count AND world_count>0 AND (SELECT tick FROM rpg.installation)=t,'delegated purchase preserves independent outcomes');
  SELECT * INTO STRICT f FROM rpg.installation;
  v:=tycoon.read_player(f.id,f.revision,f.context_epoch,f.config_digest,ARRAY[mandate]);
  PERFORM rpg.require(v->'records'='[]'::jsonb,'private mandate not exposed');
  PERFORM pg_temp.reject(jsonb_set(q,'{request_id}',to_jsonb(gen_random_uuid())));
  RAISE NOTICE 'T23 middle integrated assertions passed; stale writer and private mandate rejected; safe disclosure bytes=%',octet_length(v::text);
  RAISE EXCEPTION 'discard scenario branch' USING ERRCODE='PZ023';
 EXCEPTION WHEN SQLSTATE 'PZ023' THEN NULL;
 END;
END $$;
