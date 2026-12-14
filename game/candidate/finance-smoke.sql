-- Synthetic test only. No actual campaign identities or fictional state.
CREATE TEMP TABLE candidate_manifest(doc jsonb);
INSERT INTO candidate_manifest VALUES(jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'manifest'::jsonb,'{modules,tycoon,config,pool_digest}',to_jsonb((SELECT rpg.digest(doc) FROM tycoon.catalog))),'{modules,tycoon,config,adapter_digest}',to_jsonb((SELECT rpg.digest(doc) FROM tycoon.adapter_catalog))),'{modules,tycoon,config,anchor}',to_jsonb('2000-01-10T20:00:00'::text)),'{modules,tycoon,config,base_attributes}','{"STR":"100","AGI":"100","CON":"100","INT":"100","COM":"100","PER":"100","SPI":"100","CHA":"100","LUCK":"100"}'::jsonb));
-- Legacy independent component fixture explicitly opts out of strict integrated genesis.
UPDATE candidate_manifest SET doc=jsonb_set(doc,'{modules,tycoon,config,genesis_required}','false');
CREATE FUNCTION pg_temp.e(action text,args jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('action',action,'tick','0','args',args)
$$;
CREATE FUNCTION pg_temp.req(effects jsonb,scopes text[],mandates text[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('installation_id',id,'interface_version',1,'core_version',core_version,'request_id',gen_random_uuid(),'expected_revision',revision::text,'context_epoch',context_epoch::text,'config_digest',config_digest,'authorization',jsonb_build_object('reference','synthetic GM test authority','max_tick','0','scopes',to_jsonb(scopes),'mandates',to_jsonb(mandates)),'target_tick','0','effects',effects) FROM rpg.installation
$$;
CREATE FUNCTION pg_temp.checked(p jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb;
BEGIN
 r:=rpg.commit(p);
 PERFORM rpg.require(r->>'status'='committed' AND rpg.verify((p->>'installation_id')::uuid,(p->>'request_id')::uuid,rpg.digest(p))->>'status'='verified','commit/verify mismatch');
 RETURN r;
END $$;
CREATE FUNCTION pg_temp.reject(p jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n bigint:=(SELECT revision FROM rpg.installation); t bigint:=(SELECT count(*) FROM rpg_ledger.transfers);
BEGIN
 BEGIN
  PERFORM rpg.commit(p);
  RAISE EXCEPTION 'negative unexpectedly succeeded' USING ERRCODE='PZ099';
 EXCEPTION WHEN SQLSTATE '22023' OR unique_violation OR no_data_found THEN NULL;
 END;
 PERFORM rpg.require((SELECT revision FROM rpg.installation)=n AND (SELECT count(*) FROM rpg_ledger.transfers)=t AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE id=(p->>'request_id')::uuid),'negative test mutated state');
END $$;
CREATE FUNCTION pg_temp.entity(i uuid,t text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.e('entity.create',jsonb_build_object('id',i,'type',t,'label','synthetic entity','visibility','private'))
$$;
CREATE FUNCTION pg_temp.account(i uuid,owner uuid,nonnegative boolean) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.e('ledger.account',jsonb_build_object('id',i,'owner_id',owner,'denomination','CR','label','synthetic account','nonnegative',nonnegative))
$$;
CREATE FUNCTION pg_temp.transfer(a uuid,b uuid,v text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.e('ledger.transfer',jsonb_build_object('id',gen_random_uuid(),'debit',a,'credit',b,'amount',v))
$$;
CREATE FUNCTION pg_temp.record(i uuid,t text,owner uuid,d jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.e('record.create',jsonb_build_object('id',i,'type',t,'entity_id',owner,'schema_version',1,'visibility','private','data',d))
$$;
CREATE FUNCTION pg_temp.fact(i uuid,kind text,a uuid,b uuid,amount text,classification text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.e('event.emit',jsonb_build_object('id',i,'type','tycoon.commercial_fact','visibility','private','data',jsonb_build_object('kind',kind,'debit',a,'credit',b,'amount',amount,'classification',classification,'evidence','synthetic actual occurrence')))
$$;
CREATE FUNCTION pg_temp.payment_effects(i uuid,s uuid,owner uuid,actor uuid,mandate text,a uuid,b uuid,amount text,classification text,new_fact boolean DEFAULT true) RETURNS jsonb LANGUAGE sql AS $$
 SELECT (CASE WHEN new_fact THEN jsonb_build_array(pg_temp.fact(s,'payment',a,b,amount,classification)) ELSE '[]'::jsonb END)||jsonb_build_array(pg_temp.record(i,'tycoon.payment_intent',owner,jsonb_build_object('actor',actor,'mandate',mandate,'debit',a,'credit',b,'amount',amount,'classification',classification,'actual_basis',s)),pg_temp.e('tycoon.payment',jsonb_build_object('intent_id',i)))
$$;
CREATE FUNCTION pg_temp.refund_effects(i uuid,s uuid,owner uuid,actor uuid,mandate text,original uuid,a uuid,b uuid,amount text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.fact(s,'refund',a,b,amount,'refund'),pg_temp.record(i,'tycoon.refund_intent',owner,jsonb_build_object('actor',actor,'mandate',mandate,'original_id',original,'amount',amount,'actual_basis',s)),pg_temp.e('tycoon.refund',jsonb_build_object('intent_id',i)))
$$;
-- Strict genesis has separate verified evidence; not rerun in this fixture.
DO $$
DECLARE inst uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); corp uuid:=gen_random_uuid(); vendor uuid:=gen_random_uuid(); issuer uuid:=gen_random_uuid(); delegate uuid:=gen_random_uuid(); subactor uuid:=gen_random_uuid();
 personal uuid:=gen_random_uuid(); business uuid:=gen_random_uuid(); seller uuid:=gen_random_uuid(); mint uuid:=gen_random_uuid();
 control_id uuid:=gen_random_uuid(); root_id uuid:=gen_random_uuid(); child_id uuid:=gen_random_uuid(); original uuid:=gen_random_uuid(); source_id uuid:=gen_random_uuid(); rid uuid:=gen_random_uuid();
 q jsonb; receipt jsonb; x jsonb; root_rev bigint;
 pay_scopes text[]:=ARRAY['event.emit','record.create','tycoon.payment']; refund_scopes text[]:=ARRAY['event.emit','record.create','tycoon.refund']; checks integer:=0;
BEGIN
 PERFORM rpg.initialize(inst,(SELECT doc FROM candidate_manifest),'synthetic');
 PERFORM rpg.set_lifecycle(inst,0,0,'design','testing','synthetic',gen_random_uuid());
 q:=pg_temp.req(jsonb_build_array(pg_temp.entity(p,'tycoon.actor'),pg_temp.entity(corp,'tycoon.organization'),pg_temp.entity(vendor,'tycoon.counterparty'),pg_temp.entity(issuer,'tycoon.organization'),pg_temp.entity(delegate,'tycoon.actor'),pg_temp.entity(subactor,'tycoon.actor'),pg_temp.account(personal,p,true),pg_temp.account(business,corp,true),pg_temp.account(seller,vendor,true),pg_temp.account(mint,issuer,false),pg_temp.transfer(mint,personal,'100'),pg_temp.transfer(mint,business,'100'),pg_temp.transfer(mint,seller,'1000')),ARRAY['entity.create','ledger.account','ledger.transfer']);
 PERFORM pg_temp.checked(q);
 q:=pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.establish',jsonb_build_object('principal',p,'treasuries',jsonb_build_array(jsonb_build_object('beneficiary',personal,'issuer',mint)))),pg_temp.record(control_id,'tycoon.control_evidence',p,jsonb_build_object('principal',p,'organization',corp,'ownership_fraction','1','control_basis','majority')),pg_temp.e('tycoon.register_control',jsonb_build_object('evidence_id',control_id)),pg_temp.record(root_id,'tycoon.mandate',delegate,jsonb_build_object('principal',p,'scope',jsonb_build_object('actions',jsonb_build_array('tycoon.payment','tycoon.refund'),'accounts',jsonb_build_array(business),'delegator',p),'reserved','[]'::jsonb,'parent','','effective_tick','0','revoked_tick','')),pg_temp.record(child_id,'tycoon.mandate',subactor,jsonb_build_object('principal',p,'scope',jsonb_build_object('actions',jsonb_build_array('tycoon.payment'),'accounts',jsonb_build_array(business),'delegator',delegate),'reserved','[]'::jsonb,'parent',root_id,'effective_tick','0','revoked_tick',''))),ARRAY['tycoon.establish','record.create','tycoon.register_control']);
 PERFORM pg_temp.checked(q);
 -- Direct payment and exact replay.
 q:=pg_temp.req(pg_temp.payment_effects(original,source_id,p,p,'',personal,seller,'50','external'),pay_scopes);
 receipt:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(personal)=150 AND tycoon.balance(seller)=1050 AND tycoon.debt('CR')=0 AND rpg.commit(q)=receipt,'external payment and replay'); checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),source_id,p,p,'',personal,seller,'50','external',false),pay_scopes));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,seller,'151','external'),pay_scopes));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.transfer(personal,seller,'1')),ARRAY['ledger.transfer']));checks:=checks+1;
 -- Internal-group and circular payment are real transfers, but not eligible.
 PERFORM pg_temp.checked(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,business,'10','external'),pay_scopes));
 PERFORM rpg.require(tycoon.balance(personal)=140 AND tycoon.balance(business)=110,'controlled recipient excluded'); checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,seller,'140','circular'),pay_scopes));
 PERFORM rpg.require(tycoon.balance(personal)=0,'circular excluded');checks:=checks+1;
 -- Refund shortfall persists without a negative balance or penalty.
 PERFORM pg_temp.checked(pg_temp.req(pg_temp.refund_effects(rid,gen_random_uuid(),p,p,'',original,seller,personal,'50'),refund_scopes));
 PERFORM rpg.require(tycoon.balance(personal)=0 AND tycoon.debt('CR')=50,'refund shortfall'); checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(pg_temp.refund_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',original,seller,personal,'1'),refund_scopes)); checks:=checks+1;
 -- Actual delegated controlled-company spending settles personal rebate after debt offset.
 q:=pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),corp,subactor,child_id::text,business,seller,'40','external'),pay_scopes,ARRAY[child_id::text]);
 PERFORM pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(business)=70 AND tycoon.balance(personal)=30 AND tycoon.debt('CR')=0,'delegation and debt offset');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,subactor,child_id::text,personal,seller,'1','external'),pay_scopes,ARRAY[child_id::text]));checks:=checks+1;
 -- Root revocation invalidates all descendant mandates.
 SELECT revision INTO root_rev FROM rpg.records WHERE id=root_id;
 PERFORM pg_temp.checked(pg_temp.req(jsonb_build_array(pg_temp.e('record.patch',jsonb_build_object('id',root_id,'expected_revision',root_rev::text,'set',jsonb_build_object('revoked_tick','0')))),ARRAY['record.patch']));
 PERFORM pg_temp.reject(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),corp,subactor,child_id::text,business,seller,'1','external'),pay_scopes,ARRAY[child_id::text]));checks:=checks+1;
 PERFORM rpg.require(rpg.player_view(inst,ARRAY[control_id,root_id,child_id,original,rid])->'records'='[]'::jsonb,'private projection leak');checks:=checks+1;
 BEGIN
  UPDATE tycoon.finance SET debt_after=1 WHERE id=rid;
  RAISE EXCEPTION 'tamper allowed' USING ERRCODE='PZ099';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'immutable history' THEN RAISE; END IF;
 END;
 checks:=checks+1;
 RAISE NOTICE 'candidate finance checks=% passed; no private details emitted',checks;
END $$;
