-- Disposable synthetic test only. No campaign identities or state.
CREATE TEMP TABLE fixture_manifest (doc jsonb);
INSERT INTO fixture_manifest VALUES(jsonb_set(:'manifest'::jsonb,'{modules,tycoon,config,pool_digest}',to_jsonb((SELECT rpg.digest(doc) FROM tycoon.catalog))));
CREATE FUNCTION pg_temp.effect(action text,args jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('action',action,'tick','0','args',args)
$$;
CREATE FUNCTION pg_temp.request(effects jsonb,scopes text[],mandates text[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('installation_id',id,'interface_version',1,'core_version',core_version,'request_id',gen_random_uuid(),'expected_revision',revision::text,'context_epoch',context_epoch::text,'config_digest',config_digest,'authorization',jsonb_build_object('reference','isolated synthetic test','max_tick','0','scopes',to_jsonb(scopes),'mandates',to_jsonb(mandates)),'target_tick','0','effects',effects) FROM rpg.installation
$$;
CREATE FUNCTION pg_temp.checked(req jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE result jsonb;
BEGIN
 result:=rpg.commit(req);
 PERFORM rpg.require(result->>'status'='committed' AND rpg.verify((req->>'installation_id')::uuid,(req->>'request_id')::uuid,rpg.digest(req))->>'status'='verified','commit/verify mismatch');
 RETURN result;
END $$;
CREATE FUNCTION pg_temp.rejected(req jsonb) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
  PERFORM rpg.commit(req);
  RAISE EXCEPTION 'negative fixture unexpectedly succeeded' USING ERRCODE='PZ099';
 EXCEPTION WHEN SQLSTATE '22023' OR unique_violation THEN NULL;
 END;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations WHERE id=(req->>'request_id')::uuid),'rejected operation persisted');
END $$;
DO $$
DECLARE i uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); source uuid:=gen_random_uuid();
 debit uuid:=gen_random_uuid(); credit uuid:=gen_random_uuid(); mint uuid:=gen_random_uuid();
 credit_record uuid:=gen_random_uuid(); bad_record uuid:=gen_random_uuid(); payment_record uuid:=gen_random_uuid();
 req jsonb; result jsonb; replay jsonb; x uuid; elapsed timestamp with time zone; baseline bigint; after_revision bigint; prior_draws bigint;
BEGIN
 PERFORM rpg.initialize(i,(SELECT doc FROM fixture_manifest),'synthetic fixture');
 PERFORM rpg.set_lifecycle(i,0,0,'design','testing','synthetic fixture',gen_random_uuid());
 req:=pg_temp.request(jsonb_build_array(
 pg_temp.effect('entity.create',jsonb_build_object('id',a,'type','tycoon.actor','label','fixture A','visibility','player')),
 pg_temp.effect('entity.create',jsonb_build_object('id',b,'type','tycoon.counterparty','label','fixture B','visibility','private')),
 pg_temp.effect('entity.create',jsonb_build_object('id',source,'type','tycoon.organization','label','fixture source','visibility','private')),
 pg_temp.effect('ledger.account',jsonb_build_object('id',debit,'owner_id',a,'denomination','CR','label','fixture debit','nonnegative',true)),
 pg_temp.effect('ledger.account',jsonb_build_object('id',credit,'owner_id',b,'denomination','CR','label','fixture credit','nonnegative',true)),
 pg_temp.effect('ledger.account',jsonb_build_object('id',mint,'owner_id',source,'denomination','CR','label','fixture source','nonnegative',false)),
 pg_temp.effect('ledger.transfer',jsonb_build_object('id',gen_random_uuid(),'debit',mint,'credit',debit,'amount','100.00')),
 pg_temp.effect('record.create',jsonb_build_object('id',credit_record,'type','tycoon.fixture_credit','entity_id',a,'schema_version',1,'visibility','private','data',jsonb_build_object('class','standard','luck','100'))),
 pg_temp.effect('record.create',jsonb_build_object('id',bad_record,'type','tycoon.fixture_credit','entity_id',a,'schema_version',1,'visibility','private','data',jsonb_build_object('class','standard','luck','0'))),
 pg_temp.effect('record.create',jsonb_build_object('id',payment_record,'type','tycoon.fixture_payment','entity_id',a,'schema_version',1,'visibility','private','data',jsonb_build_object('debit',debit,'credit',credit,'amount','20.00','rebate_debit',mint,'rebate_credit',debit,'eligible',true,'mandate','fixture-authorization')))
 ),ARRAY['entity.create','record.create','ledger.account','ledger.transfer']);
 PERFORM pg_temp.checked(req);
 -- Staged speculative RNG cannot consume credit or leak a selected result.
 req:=pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.draw',jsonb_build_object('credit_id',credit_record))),ARRAY['tycoon.draw']);
 baseline:=(SELECT revision FROM rpg.installation);
 result:=rpg.resolve(req);
 PERFORM rpg.require(result->>'status'='preview_validated' AND NOT(result?'effects') AND (SELECT count(*) FROM rpg.draws)=0 AND (SELECT count(*) FROM tycoon.grants)=0,'preview mutated or disclosed');
 result:=rpg.stage(req);
 PERFORM rpg.require(result->>'status'='pending' AND (SELECT count(*) FROM rpg.draws)=0 AND (SELECT revision FROM rpg.installation)=baseline,'stage mutation');
 result:=rpg.apply_pending(i,(req->>'request_id')::uuid,rpg.digest(req));
 PERFORM rpg.require(result->>'status'='committed' AND rpg.verify(i,(req->>'request_id')::uuid,rpg.digest(req))->>'status'='verified','nested draw verify');
 PERFORM rpg.require((SELECT count(*) FROM rpg.draws)=3 AND (SELECT count(*) FROM tycoon.grants)=1,'draw cardinality');
 replay:=rpg.commit(req);
 PERFORM rpg.require(replay=result AND (SELECT count(*) FROM rpg.draws)=3,'draw replay');
 PERFORM pg_temp.rejected(pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.draw',jsonb_build_object('credit_id',credit_record))),ARRAY['tycoon.draw']));
 PERFORM pg_temp.rejected(pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.draw',jsonb_build_object('credit_id',bad_record))),ARRAY['tycoon.draw']));
 PERFORM rpg.require((SELECT count(*) FROM rpg.draws)=3,'negative draw mutation');
 PERFORM rpg.require(rpg.player_view(i,ARRAY[credit_record,bad_record,payment_record])->'records'='[]'::jsonb,'private record leak');
 -- A missing mandate must not settle or create any rebate.
 req:=pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.payment',jsonb_build_object('intent_id',payment_record))),ARRAY['tycoon.payment']);
 PERFORM pg_temp.rejected(req);
 req:=pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.payment',jsonb_build_object('intent_id',payment_record))),ARRAY['tycoon.payment'],ARRAY['fixture-authorization']);
 result:=pg_temp.checked(req);
 PERFORM rpg.require((SELECT balance FROM rpg_ledger.balances WHERE id=debit)=120 AND (SELECT balance FROM rpg_ledger.balances WHERE id=credit)=20 AND (SELECT balance FROM rpg_ledger.balances WHERE id=mint)=-140,'ledger arithmetic');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.payments)=1 AND (SELECT count(*) FROM rpg_ledger.transfers)=3 AND rpg.commit(req)=result,'settlement replay');
 PERFORM pg_temp.rejected(pg_temp.request(jsonb_build_array(pg_temp.effect('tycoon.payment',jsonb_build_object('intent_id',payment_record))),ARRAY['tycoon.payment'],ARRAY['fixture-authorization']));
 PERFORM rpg.require((SELECT count(*) FROM rpg_ledger.transfers)=3,'duplicate settlement');
 -- Tampering must fail before mutation. This is a disposable fixture only.
 BEGIN
  UPDATE tycoon.grants SET quantity=quantity+1;
  RAISE EXCEPTION 'immutable grant mutation succeeded' USING ERRCODE='PZ099';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'immutable history' THEN RAISE; END IF;
 END;
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=0,'unexpected fixture tick');
 RAISE NOTICE 'isolated nested RNG/ledger smoke assertions passed (no catalog results emitted)';
END $$;
