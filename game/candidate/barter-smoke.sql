-- NEW T-21: genuine nonfungible title exchange with known and later-resolved consideration.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);person uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');dealer uuid;dcr uuid;out_asset uuid;in_asset uuid;purchase_ref uuid;pay_ref uuid;fid uuid;leg uuid;out_title uuid;in_title uuid;basis_ref uuid;
 data_value jsonb;v jsonb;effects jsonb;q jsonb;r jsonb;f rpg.installation%ROWTYPE;report jsonb;before_cash numeric;before_debt numeric;dealer_cash numeric;net numeric;checks integer:=0;i integer;rev bigint;
 sc text[]:=ARRAY['record.create','event.emit','tycoon.exchange_barter'];rc text[]:=ARRAY['event.emit','tycoon.resolve_barter'];
BEGIN
 SELECT a.id,a.owner_id INTO STRICT dcr,dealer FROM rpg_ledger.accounts a JOIN rpg_ledger.transfers tr ON tr.credit=a.id JOIN tycoon.fx_settlement x ON x.sell_transfer=tr.id LIMIT 1;
 FOR i IN 1..2 LOOP
  out_asset:=gen_random_uuid();in_asset:=gen_random_uuid();purchase_ref:=gen_random_uuid();pay_ref:=gen_random_uuid();fid:=gen_random_uuid();leg:=gen_random_uuid();out_title:=gen_random_uuid();in_title:=gen_random_uuid();
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.entity(out_asset,'tycoon.asset'),pg_temp.entity(in_asset,'tycoon.asset')),t),ARRAY['entity.create'],t));
  data_value:=jsonb_build_object('asset_id',out_asset,'ownership_fraction','1','control',true,'description','synthetic actual whole asset','denomination','CR');
  v:=jsonb_build_object('kind','purchase','asset_id',out_asset,'prior_step','','from_owner',dealer,'to_owner',p,'title_id',gen_random_uuid(),'debit',person,'credit',dcr,'amount','2','payment_id',pay_ref,'actor',p,'mandate','','basis','synthetic actual original independent purchase');
  effects:=pg_temp.retime(jsonb_build_array(pg_temp.record((v->>'title_id')::uuid,'tycoon.asset_title',p,data_value)),t)||pg_temp.retime(pg_temp.payment_effects(pay_ref,gen_random_uuid(),p,p,'',person,dcr,'2','external'),t)||pg_temp.economic_fact(purchase_ref,'tycoon.title_exchange_fact','tycoon.exchange_title',v,t);
  PERFORM pg_temp.checked(pg_temp.time_req(effects,ARRAY['record.create','event.emit','tycoon.payment','tycoon.exchange_title'],t));
  v:=jsonb_build_object('principal',p,'counterparty',dealer,'outgoing_asset',out_asset,'incoming_asset',in_asset,'outgoing_prior',purchase_ref,'incoming_prior','','outgoing_title',out_title,'incoming_title',in_title,'incoming_leg',leg,'currency',CASE WHEN i=1 THEN 'CR' ELSE '' END,'amount_minor',CASE WHEN i=1 THEN '300' ELSE '' END,'valuation_basis',CASE WHEN i=1 THEN 'synthetic actual independently agreed 3 CR exchange basis' ELSE '' END,'basis','synthetic independent actual voluntary swap of distinct useful goods, no circular arrangement','consent',true);
  effects:=pg_temp.retime(jsonb_build_array(pg_temp.record(out_title,'tycoon.asset_title',dealer,data_value),pg_temp.record(in_title,'tycoon.asset_title',p,data_value||jsonb_build_object('asset_id',in_asset)),pg_temp.at_effect('event.emit',jsonb_build_object('id',leg,'type','tycoon.barter_leg','visibility','private','data',jsonb_build_object('barter_id',fid)),t)),t);
  before_cash:=tycoon.balance(person);dealer_cash:=tycoon.balance(dcr);before_debt:=tycoon.debt('CR');rev:=(SELECT revision FROM rpg.installation);
  PERFORM pg_temp.reject(pg_temp.time_req(effects||pg_temp.economic_fact(fid,'tycoon.barter_fact','tycoon.exchange_barter',v||'{"consent":false}',t),sc,t));checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.time_req(effects||pg_temp.economic_fact(fid,'tycoon.barter_fact','tycoon.exchange_barter',v||'{"outgoing_prior":""}',t),sc,t));checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.time_req(effects||pg_temp.economic_fact(fid,'tycoon.barter_fact','tycoon.exchange_barter',v||'{"currency":"","amount_minor":"300"}',t),sc,t));checks:=checks+1;
  q:=pg_temp.time_req(effects||pg_temp.economic_fact(fid,'tycoon.barter_fact','tycoon.exchange_barter',v,t),sc,t);r:=pg_temp.checked(q);
  SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_barter(f.id,f.revision,f.context_epoch,f.config_digest,fid);
  PERFORM rpg.require((tycoon.title_at(out_asset,rev)).to_owner=p AND (tycoon.title_at(out_asset,f.revision)).to_owner=dealer AND (tycoon.title_at(in_asset,f.revision)).to_owner=p AND tycoon.title_visible(in_title,in_asset::text,f.revision) AND NOT tycoon.title_visible(out_title,out_asset::text,f.revision) AND tycoon.balance(dcr)=dealer_cash AND rpg.commit(q)=r,'atomic both actual title legs, historical custody, no invented consideration transfer');checks:=checks+1;
  IF i=1 THEN
   net:=greatest(0,6-before_debt);
   PERFORM rpg.require(report->>'basis'='settled' AND (report->>'rebate_cash')::numeric=net AND tycoon.balance(person)=before_cash+net AND tycoon.debt('CR')=greatest(0,before_debt-6) AND (SELECT count(*) FROM tycoon.barter_basis WHERE barter_id=fid)=1,'exact agreed monetary basis and debt-adjusted rebate');checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.barter_basis_fact','tycoon.resolve_barter',jsonb_build_object('barter_id',fid,'currency','CR','amount_minor','300','valuation_basis','synthetic duplicate'),t),rc,t));checks:=checks+1;
  ELSE
   PERFORM rpg.require(report->>'basis'='unresolved' AND report->'rebate_cash'='null'::jsonb AND tycoon.balance(person)=before_cash AND tycoon.debt('CR')=before_debt AND NOT EXISTS(SELECT 1 FROM tycoon.barter_basis WHERE barter_id=fid),'unvalued barter settles titles without fabricated currency');checks:=checks+1;
   v:=jsonb_build_object('barter_id',fid,'currency','CR','amount_minor','400','valuation_basis','synthetic independently confirmed genuine agreed consideration of original exchange');
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.barter_basis_fact','tycoon.resolve_barter',v||'{"valuation_basis":""}',t),rc,t));checks:=checks+1;
   basis_ref:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.economic_fact(basis_ref,'tycoon.barter_basis_fact','tycoon.resolve_barter',v,t),rc,t);r:=pg_temp.checked(q);
   SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_barter(f.id,f.revision,f.context_epoch,f.config_digest,fid);net:=greatest(0,8-before_debt);
   PERFORM rpg.require(report->>'basis'='settled' AND (report->>'rebate_cash')::numeric=net AND tycoon.balance(person)=before_cash+net AND tycoon.debt('CR')=greatest(0,before_debt-8) AND (tycoon.title_at(in_asset,f.revision)).to_owner=p AND (SELECT count(*) FROM tycoon.barter_basis WHERE barter_id=fid)=1 AND rpg.commit(q)=r,'actual later agreed basis, exact one-time rebate without repeating title transfer');checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.barter_basis_fact','tycoon.resolve_barter',v,t),rc,t));checks:=checks+1;
  END IF;
 END LOOP;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.barter','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.read_barter(uuid,bigint,bigint,text,uuid)','EXECUTE') AND position('synthetic' in report::text)=0,'private barter evidence, targeted safe projection');checks:=checks+1;
 RAISE NOTICE 'candidate barter checks=% passed; two actual exchanges, agreed and later resolved basis; report bytes=%',checks,octet_length(report::text);
END $$;
