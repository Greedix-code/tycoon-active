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

END $$;
-- Continues only within disposable synthetic testing installation.
CREATE FUNCTION pg_temp.at_effect(action text,args jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('action',action,'tick',t::text,'args',args)
$$;
CREATE FUNCTION pg_temp.time_req(effects jsonb,scopes text[],target bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('installation_id',id,'interface_version',1,'core_version',core_version,'request_id',gen_random_uuid(),'expected_revision',revision::text,'context_epoch',context_epoch::text,'config_digest',config_digest,'authorization',jsonb_build_object('reference','synthetic GM time authorization','max_tick',target::text,'scopes',to_jsonb(scopes),'mandates','[]'::jsonb),'target_tick',target::text,'effects',effects) FROM rpg.installation
$$;
-- Synthetic actual delivery/activation evidence for genuinely drawn fixture outcomes.
CREATE FUNCTION pg_temp.delivery_fact(fact uuid,credit uuid,ordinal_value integer,entry text,record_ref uuid,skill_ref text,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.at_effect('event.emit',jsonb_build_object('id',fact,'type','tycoon.delivery_fact','visibility','private','data',jsonb_build_object('credit_id',credit,'ordinal',ordinal_value::text,'entry_id',entry,'actual_record',record_ref,'skill_id',skill_ref,'basis','synthetic verified fulfillment evidence')),t)
$$;
CREATE FUNCTION pg_temp.activation_effects(fact uuid,delivery uuid,entry text,consent boolean,skill_ref text,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',fact,'type','tycoon.activation_fact','visibility','private','data',jsonb_build_object('delivery_id',delivery,'entry_id',entry,'consent',consent,'skill_id',skill_ref,'basis','synthetic actual activation choice')),t),pg_temp.at_effect('tycoon.activate',jsonb_build_object('fact_id',fact),t))
$$;
-- Test only: use actual already-drawn entitlement, never substitute a selected draw.
CREATE FUNCTION pg_temp.qualitative_effects(fact uuid,delivery uuid,entry text,recipient uuid,outcome uuid,t bigint,consent boolean DEFAULT true) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',outcome,'type','tycoon.knowledge','entity_id',recipient,'schema_version',1,'visibility','private','data',jsonb_build_object('subject_id',recipient,'claim',(tycoon.catalog_entry(entry)->>'effect')||' | synthetic verified actual compatible outcome','source','system.reward:'||delivery::text,'confidence','verified','disclosed_tick',t::text)),t))||
 jsonb_set(jsonb_set(pg_temp.activation_effects(fact,delivery,entry,consent,'',t),'{0,args,data,recipient_id}',to_jsonb(recipient::text)), '{0,args,data,outcome_id}',to_jsonb(outcome::text))
$$;
-- Synthetic cultivation through real operations, not hand-written state rows.
CREATE FUNCTION pg_temp.cult_effects(fid uuid,p uuid,k text,mid uuid,ft bigint,tt bigint,eng bigint,d jsonb,compat text DEFAULT '')
RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',fid,'type','tycoon.cultivation_fact','visibility','private',
 'data',jsonb_build_object('principal',p::text,'kind',k,'method_id',mid::text,'from_tick',ft::text,'to_tick',tt::text,'engaged',eng::text,'details',d,'basis','synthetic actual authorized cultivation fact','compatibility',compat)),tt),
 pg_temp.at_effect('tycoon.cultivate',jsonb_build_object('fact_id',fid),tt))
$$;

-- Deterministic isolated CONTRACT fixture only: one independently drawn credit is used as a
-- foreign-key/provenance scaffold. Substitute catalog entry inside a rolled-back subtransaction;
-- never claim this scaffold is a genuine outcome, never alter RNG/seed, never persist substitution.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority); learner uuid:=gen_random_uuid(); credit uuid; grant_before jsonb; draw_before text; tick_before bigint; rev_before bigint; t bigint; entry text; rid uuid; did uuid; fid uuid; outcome uuid; actid uuid; method_ref uuid:=gen_random_uuid(); prior uuid; q jsonb; receipt jsonb; effects jsonb; v jsonb; b jsonb; a jsonb; gain numeric; expected numeric; ap numeric; n integer:=0; mats integer:=0; methods integer:=0; transfers integer:=0; sc text[]:=ARRAY['record.create','event.emit','tycoon.activate']; ds text[]:=ARRAY['record.create','event.emit','tycoon.deliver']; cs text[]:=ARRAY['event.emit','tycoon.cultivate','time.advance']; hs text[]:=ARRAY['event.emit','tycoon.condition_record'];
BEGIN
 t:=(SELECT tick FROM rpg.installation);
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.system_start','{}',t)),ARRAY['tycoon.system_start'],t));
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.progress_start','{}',t)),ARRAY['tycoon.progress_start'],t));
 SELECT id INTO STRICT credit FROM tycoon.entitlement WHERE source_kind='awakening' AND ordinal=1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.draw',jsonb_build_object('credit_id',credit),t)),ARRAY['tycoon.draw'],t));
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.entity(learner,'tycoon.actor'),pg_temp.record(method_ref,'tycoon.cultivation_method',p,'{"efficiency":"1","capacity":"1","recovery":"1","purification":"1","passive_fraction":"0","min_realm":"1","max_realm":"0","basis":"synthetic known method"}'),pg_temp.at_effect('tycoon.register_method',jsonb_build_object('method_id',method_ref),t)),ARRAY['entity.create','record.create','tycoon.register_method'],t));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'initiate',method_ref,t,t+1,1,'{"density":"1","consent":true}'),cs,t+1));t:=t+1;
 prior:=gen_random_uuid();
 v:=jsonb_build_object('principal',p,'kind','assess','prior_id','','label','healthy','symptom','','ordinary',false,'from_tick',t::text,'treatment_id','','activation_fact','','conflict_id','','consent',true,'basis','synthetic condition');
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',prior,'type','tycoon.condition_fact','visibility','private','data',v),t),pg_temp.at_effect('tycoon.condition_record',jsonb_build_object('fact_id',prior),t)),hs,t));
 SELECT to_jsonb(g) INTO STRICT grant_before FROM tycoon.reward_grant g WHERE credit_id=credit;
 SELECT rpg.digest(jsonb_agg(to_jsonb(d) ORDER BY d.id)) INTO draw_before FROM rpg.draws d;
 SELECT revision,tick INTO rev_before,tick_before FROM rpg.installation;
 FOREACH entry IN ARRAY ARRAY['R5-5-A','R5-5-B','R5-6-A','R5-6-B','R5-8-A','R5-8-B','R5-9-A','R5-9-B','R1-6-A','R1-6-B','R1-7-A','R1-7-B','R1-8-A','R1-8-B','R1-9-A','R1-9-B','R1-1-B','R3-1-B'] LOOP
  BEGIN
   ALTER TABLE tycoon.reward_grant DISABLE TRIGGER immutable;
   UPDATE tycoon.reward_grant SET entry_id=entry,quantity=1 WHERE credit_id=credit;
   ALTER TABLE tycoon.reward_grant ENABLE TRIGGER immutable;
   rid:=gen_random_uuid();fid:=gen_random_uuid();did:=tycoon.id_for(credit,'delivery:1');
   q:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',rid,'type','tycoon.reward_instance','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('credit_id',credit,'ordinal','1','entry_id',entry,'adapter',tycoon.adapter_for(entry)->>'adapter','description','deterministic contract fixture, not RNG outcome','basis','isolated explicit substitution')),t),pg_temp.delivery_fact(fid,credit,1,entry,rid,'',t),pg_temp.at_effect('tycoon.deliver',jsonb_build_object('fact_id',fid),t)),ds,t);
   PERFORM pg_temp.checked(q);
   IF tycoon.qualitative_material(entry) THEN
    fid:=gen_random_uuid();outcome:=gen_random_uuid();
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(fid,did,entry,true,'',t),ARRAY['event.emit','tycoon.activate'],t));
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.qualitative_effects(fid,did,entry,p,outcome,t,false),sc,t));
    effects:=pg_temp.qualitative_effects(fid,did,entry,p,outcome,t);
    IF entry IN('R5-5-A','R5-5-B') THEN
     DECLARE injury uuid:=gen_random_uuid();remedy uuid:=gen_random_uuid(); 
     BEGIN
      v:=jsonb_build_object('principal',p,'kind','exposure','prior_id',prior::text,'label','injured','symptom','synthetic compatible immortal damage','ordinary',false,'from_tick',t::text,'treatment_id','','activation_fact','','conflict_id','','consent',true,'basis','synthetic actual damage');
      PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',injury,'type','tycoon.condition_fact','visibility','private','data',v),t),pg_temp.at_effect('tycoon.condition_record',jsonb_build_object('fact_id',injury),t)),hs,t));
      PERFORM pg_temp.reject(pg_temp.time_req(effects,sc,t));
      v:=v||jsonb_build_object('kind','remedy','prior_id',injury::text,'label','healthy','symptom','','activation_fact',fid::text,'basis','synthetic compatible complete restoration');
      effects:=effects||jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',remedy,'type','tycoon.condition_fact','visibility','private','data',v),t),pg_temp.at_effect('tycoon.condition_record',jsonb_build_object('fact_id',remedy),t));
     END;
    END IF;
    q:=pg_temp.time_req(effects,sc||ARRAY['tycoon.condition_record'],t);receipt:=pg_temp.checked(q);
    actid:=tycoon.id_for(did,'activation');
    PERFORM rpg.require(tycoon.material_remaining(did,(SELECT revision FROM rpg.installation))=0 AND EXISTS(SELECT 1 FROM rpg.records WHERE id=outcome AND entity_id=p) AND (SELECT count(*) FROM tycoon.reward_effect WHERE activation_id=actid)=jsonb_array_length(tycoon.adapter_for(entry)->'mechanical_effects') AND rpg.commit(q)=receipt,'upper material exact activation, durable outcome, stock and retry');
    IF entry IN('R5-5-A','R5-5-B') THEN PERFORM rpg.require(tycoon.condition_at((SELECT revision+1 FROM rpg.installation))->>'label'='healthy','actual compatible damage restored'); END IF;
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.qualitative_effects(gen_random_uuid(),did,entry,p,gen_random_uuid(),t),sc,t));
    SELECT coalesce(sum(e.value),0)*12000 INTO gain FROM tycoon.reward_effect e WHERE e.activation_id=actid AND e.domain='work' AND e.target='cultivation';
    IF gain>0 THEN
     b:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t);
     q:=pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',method_ref,t,t,0,jsonb_build_object('activation_id',actid)),cs,t);
     PERFORM pg_temp.checked(q);a:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t);
     PERFORM rpg.require((a->>'work_n')::numeric-(b->>'work_n')::numeric+((a->>'stage')::numeric-(b->>'stage')::numeric)*tycoon.stage_work_n((b->>'realm')::integer)=gain,'exact high-order work retained');
     PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',method_ref,t,t,0,jsonb_build_object('activation_id',actid)),cs,t));
    END IF;
    mats:=mats+1;
   ELSIF entry IN('R1-1-B','R3-1-B') THEN
    fid:=gen_random_uuid();outcome:=gen_random_uuid();ap:=tycoon.ap_total((SELECT revision FROM rpg.installation));
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.qualitative_effects(fid,did,entry,learner,outcome,t,false),sc,t));
    q:=pg_temp.time_req(pg_temp.qualitative_effects(fid,did,entry,learner,outcome,t),sc,t);receipt:=pg_temp.checked(q);
    PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.records WHERE id=outcome AND entity_id=learner) AND tycoon.ap_total((SELECT revision FROM rpg.installation))=ap AND (entry<>'R1-1-B' OR EXISTS(SELECT 1 FROM tycoon.method_comprehension WHERE delivery_id=did AND principal=learner AND method_id=outcome)) AND rpg.commit(q)=receipt,'willing other learner exact scope without personal AP');
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.qualitative_effects(gen_random_uuid(),did,entry,learner,gen_random_uuid(),t),sc,t));
    transfers:=transfers+1;
   ELSE
    IF right(entry,2)='-B' THEN PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,entry,true,'',t),ARRAY['event.emit','tycoon.activate'],t));END IF;
    PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.method_comprehension WHERE delivery_id=did AND principal=p AND method_id=rid AND catalog_effect=tycoon.catalog_entry(entry)->>'effect') AND EXISTS(SELECT 1 FROM tycoon.cultivation_method WHERE id=rid AND principal=p),'upper method actual comprehension and practice registry');
    b:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t);
    PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'switch',rid,t,t,0,'{"consent":true}'),cs,t));
    q:=pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'practice',rid,t,t+1,1,'{"density":"1","mode":"active"}'),cs,t+1);
    PERFORM pg_temp.checked(q);a:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t+1);
    PERFORM rpg.require(a->>'method_id'=rid::text AND (a->>'work_n')::numeric+((a->>'stage')::numeric-(b->>'stage')::numeric)*tycoon.stage_work_n((b->>'realm')::integer)>(b->>'work_n')::numeric,'upper method actual numerical practice');
    methods:=methods+1;
   END IF;
   n:=n+1;
   RAISE EXCEPTION 'discard deterministic contract fixture' USING ERRCODE='PZ020';
  EXCEPTION WHEN SQLSTATE 'PZ020' THEN NULL;END;
  PERFORM rpg.require((SELECT to_jsonb(g) FROM tycoon.reward_grant g WHERE credit_id=credit)=grant_before AND (SELECT rpg.digest(jsonb_agg(to_jsonb(d) ORDER BY d.id)) FROM rpg.draws d)=draw_before AND (SELECT revision FROM rpg.installation)=rev_before AND (SELECT tick FROM rpg.installation)=tick_before AND NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery WHERE credit_id=credit),'fixture completely rolled back; actual draw untouched');
 END LOOP;
 PERFORM rpg.require(n=18 AND mats=8 AND methods=8 AND transfers=2,'all deterministic contract branches exercised');
 RAISE NOTICE 'T20 DETERMINISTIC CONTRACTS PASSED: material=% method=% transfer=%; actual RNG unchanged; 18 isolated fixtures rolled back',mats,methods,transfers;
END $$;
