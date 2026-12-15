-- Synthetic test only. No actual campaign identities or fictional state.
CREATE TEMP TABLE candidate_manifest(doc jsonb);
INSERT INTO candidate_manifest VALUES(jsonb_set(jsonb_set(jsonb_set(jsonb_set(:'manifest'::jsonb,'{modules,tycoon,config,pool_digest}',to_jsonb((SELECT rpg.digest(doc) FROM tycoon.catalog))),'{modules,tycoon,config,adapter_digest}',to_jsonb((SELECT rpg.digest(doc) FROM tycoon.adapter_catalog))),'{modules,tycoon,config,anchor}',to_jsonb('2000-01-10T20:00:00'::text)),'{modules,tycoon,config,base_attributes}','{"STR":"100","AGI":"100","CON":"100","INT":"100","COM":"100","PER":"100","SPI":"100","CHA":"100","LUCK":"100"}'::jsonb));
-- Legacy independent component fixture explicitly opts out of strict integrated genesis.
UPDATE candidate_manifest SET doc=jsonb_set(jsonb_set(doc,'{modules,tycoon,config,generator_digest}',to_jsonb((SELECT rpg.digest(doc) FROM tycoon.generator_config))),'{modules,tycoon,config,genesis_required}','false');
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



-- Deterministic inputs for adapter coverage ONLY in fresh disposable test instance.
-- Set stream keys before each committed draw request, never alter a result or replay.
-- This fixture is not a probability test and cannot be used in any active installation.
CREATE FUNCTION pg_temp.seed(stream_name text,bounds bigint[],low_values bigint[],high_values bigint[]) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s rpg.streams%ROWTYPE;k bytea;h bytea;candidate integer;j integer;a integer;n bigint;cutoff bigint;ok boolean;
BEGIN
 PERFORM rpg.require((SELECT lifecycle FROM rpg.installation)='testing' AND (SELECT config#>>'{modules,tycoon,config,mode}' FROM rpg.installation)='candidate-testing-only' AND cardinality(bounds)=cardinality(low_values) AND cardinality(bounds)=cardinality(high_values),'disposable deterministic input only');
 SELECT * INTO STRICT s FROM rpg.streams WHERE name=stream_name;
 FOR candidate IN 1..100000 LOOP
  k:=sha256(convert_to('v2-targeted-fixture:'||stream_name||':'||s.next_index||':'||candidate,'UTF8'));ok:=true;
  FOR j IN 1..cardinality(bounds) LOOP
   cutoff:=4294967296-(4294967296%bounds[j]);a:=0;
   LOOP
    h:=rpg.hmac256(k,convert_to(jsonb_build_array(s.algorithm,s.name,(s.next_index+j-1)::text,a)::text,'UTF8'));
    n:=get_byte(h,0)::bigint*16777216+get_byte(h,1)::bigint*65536+get_byte(h,2)::bigint*256+get_byte(h,3);a:=a+1;
    EXIT WHEN n<cutoff;PERFORM rpg.require(a<1024,'fixture rejection bound');
   END LOOP;
   IF n%bounds[j]<low_values[j] OR n%bounds[j]>high_values[j] THEN ok:=false;EXIT;END IF;
  END LOOP;
  IF ok THEN UPDATE rpg.streams SET secret=k WHERE name=stream_name;RETURN;END IF;
 END LOOP;
 RAISE EXCEPTION 'deterministic fixture input unavailable';
END $$;
CREATE FUNCTION pg_temp.at_effect(action text,args jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('action',action,'tick',t::text,'args',args)
$$;
CREATE FUNCTION pg_temp.time_req(effects jsonb,scopes text[],target bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('installation_id',id,'interface_version',1,'core_version',core_version,'request_id',gen_random_uuid(),'expected_revision',revision::text,'context_epoch',context_epoch::text,'config_digest',config_digest,'authorization',jsonb_build_object('reference','synthetic targeted fixture','max_tick',target::text,'scopes',to_jsonb(scopes),'mandates','[]'::jsonb),'target_tick',target::text,'effects',effects) FROM rpg.installation
$$;
CREATE FUNCTION pg_temp.fact_effect(fid uuid,typ text,act text,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',fid,'type',typ,'visibility','private','data',v),t),pg_temp.at_effect(act,jsonb_build_object('fact_id',fid),t))
$$;
DO $$
DECLARE i uuid:=gen_random_uuid();p uuid:=gen_random_uuid();mint_owner uuid:=gen_random_uuid();personal uuid:=gen_random_uuid();mint uuid:=gen_random_uuid();q jsonb;e jsonb;cid uuid;gg record;rev bigint;cfg jsonb;th jsonb;cat text;ti integer;ci integer;ord integer:=2;want text[]:=ARRAY['property','enterprise','currency','skill_mastery','cultivation_method','cultivation_resource','medicine'];before_luck numeric;f uuid:=gen_random_uuid();
BEGIN
 PERFORM rpg.initialize(i,(SELECT doc FROM candidate_manifest),'synthetic targeted v2 fixture');
 PERFORM rpg.set_lifecycle(i,0,0,'design','testing','synthetic',gen_random_uuid());
 PERFORM pg_temp.checked(pg_temp.req(jsonb_build_array(pg_temp.entity(p,'tycoon.actor'),pg_temp.entity(mint_owner,'tycoon.organization'),pg_temp.account(personal,p,true),pg_temp.account(mint,mint_owner,false),pg_temp.e('tycoon.establish',jsonb_build_object('principal',p,'treasuries',jsonb_build_array(jsonb_build_object('beneficiary',personal,'issuer',mint)))),pg_temp.e('tycoon.system_start','{}'),pg_temp.e('tycoon.progress_start','{}')),ARRAY['entity.create','ledger.account','tycoon.establish','tycoon.system_start','tycoon.progress_start']));
 SELECT doc INTO STRICT cfg FROM tycoon.generator_config;
 -- Two identical automatic attribute awards in one operation: freeze both rarity inputs.
 PERFORM pg_temp.seed('tycoon.theme',ARRAY[10000,10000]::bigint[],ARRAY[8500,8500]::bigint[],ARRAY[9999,9999]::bigint[]);
 SELECT (n-1)::integer INTO STRICT ci FROM jsonb_array_elements_text(cfg#>'{themes,2,categories}') WITH ORDINALITY x(v,n) WHERE v='attribute';
 PERFORM pg_temp.seed('tycoon.category',ARRAY[jsonb_array_length(cfg#>'{themes,2,categories}'),jsonb_array_length(cfg#>'{themes,2,categories}')]::bigint[],ARRAY[ci,ci]::bigint[],ARRAY[ci,ci]::bigint[]);
 PERFORM pg_temp.seed('tycoon.reward_attribute',ARRAY[9,9]::bigint[],ARRAY[8,8]::bigint[],ARRAY[8,8]::bigint[]);
 PERFORM pg_temp.seed('tycoon.rarity',ARRAY[1000000000,1000000000]::bigint[],ARRAY[0,0]::bigint[],ARRAY[299999999,299999999]::bigint[]);
 q:=pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.draw',jsonb_build_object('credit_id',tycoon.id_for(p,'entitlement:awakening:1'))),pg_temp.e('tycoon.draw',jsonb_build_object('credit_id',tycoon.id_for(p,'entitlement:awakening:2')))),ARRAY['tycoon.draw']);
 rev:=(SELECT revision FROM rpg.installation)+1;PERFORM pg_temp.checked(q);
 PERFORM rpg.require((SELECT count(*) FROM tycoon.generator_grant WHERE attribute_name='LUCK')=2 AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE luck<>100) AND tycoon.generator_luck(0,rev)=100 AND tycoon.generator_luck(0,rev+1)=100+2*(cfg#>>'{attributes,base_add_by_rarity,0}')::numeric,'batched Luck snapshot and exact accumulation');
 before_luck:=tycoon.generator_luck(0,rev+1);
 FOREACH cat IN ARRAY want LOOP
  ord:=ord+1;
  SELECT (n-1)::integer,v INTO STRICT ti,th FROM jsonb_array_elements(cfg->'themes') WITH ORDINALITY x(v,n) WHERE v->'categories'?cat;
  SELECT (n-1)::integer INTO STRICT ci FROM jsonb_array_elements_text(th->'categories') WITH ORDINALITY x(v,n) WHERE v=cat;
  PERFORM pg_temp.seed('tycoon.theme',ARRAY[10000]::bigint[],ARRAY[CASE ti WHEN 0 THEN 0 WHEN 1 THEN 4500 ELSE 8500 END]::bigint[],ARRAY[CASE ti WHEN 0 THEN 4499 WHEN 1 THEN 8499 ELSE 9999 END]::bigint[]);
  PERFORM pg_temp.seed('tycoon.category',ARRAY[jsonb_array_length(th->'categories')]::bigint[],ARRAY[ci]::bigint[],ARRAY[ci]::bigint[]);
  cid:=tycoon.id_for(p,'entitlement:awakening:'||ord);
  PERFORM pg_temp.checked(pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.draw',jsonb_build_object('credit_id',cid))),ARRAY['tycoon.draw']));
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.generator_grant x JOIN tycoon.reward_grant r USING(credit_id) WHERE x.credit_id=cid AND x.terms->>'category'=cat AND r.luck=before_luck),'deterministic route and subsequent same-tick Luck');
 END LOOP;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.fact_effect(f,'tycoon.condition_fact','tycoon.condition_record',jsonb_build_object('principal',p,'kind','assess','prior_id','','label','impaired','symptom','ordinary fatigue','ordinary',true,'from_tick','0','treatment_id','','activation_fact','','conflict_id','','consent',true,'basis','synthetic remedy fixture'),0),ARRAY['event.emit','tycoon.condition_record'],0));
 RAISE NOTICE 'targeted deterministic draw routes=7; batched attribute accumulation and subsequent Luck checked';
END $$;

-- Targeted synthetic content for the predetermined isolated fixture draws.
DO $$
DECLARE g record; p uuid; spec jsonb; a text; cat text; ri integer; item uuid; asset uuid; skill uuid; fact uuid; outcome uuid; actfact uuid; delivery uuid; e jsonb; q jsonb; rec jsonb; scopes text[]; effect_text text; curr text; beneficiary uuid; issuer uuid; issuer_owner uuid; before_balance numeric; f rpg.installation%ROWTYPE; registered_count integer:=0; delivered_count integer:=0; activated_count integer:=0; initial_draws bigint; n bigint;
BEGIN
 SELECT principal INTO STRICT p FROM tycoon.authority;
 initial_draws:=(SELECT count(*) FROM rpg.draws);
 FOR g IN SELECT rg.*,gg.terms,gg.attribute_name FROM tycoon.reward_grant rg JOIN tycoon.generator_grant gg USING(credit_id) ORDER BY rg.rarity_index LOOP
  IF g.attribute_name IS NOT NULL THEN CONTINUE;END IF;
  cat:=g.terms->>'category';ri:=(g.terms->>'rarity_index')::integer;
  a:=CASE cat
   WHEN 'skill_mastery' THEN 'mastery_entitlement' WHEN 'martial_technique' THEN 'mastery_entitlement'
   WHEN 'cultivation_method' THEN 'method_entitlement' WHEN 'martial_inheritance' THEN 'method_entitlement'
   WHEN 'enterprise' THEN 'title_delivery' WHEN 'property' THEN 'title_delivery' WHEN 'transport' THEN 'title_delivery' WHEN 'infrastructure' THEN 'title_delivery' WHEN 'cultivation_domain' THEN 'title_delivery'
   WHEN 'knowledge' THEN 'blueprint_entitlement' WHEN 'technology' THEN 'blueprint_entitlement' WHEN 'spiritual_knowledge' THEN 'blueprint_entitlement' WHEN 'formation' THEN 'blueprint_entitlement'
   WHEN 'currency' THEN 'currency_delivery' WHEN 'spiritual_currency' THEN 'currency_delivery'
   WHEN 'medicine' THEN 'consumable_delivery' WHEN 'spiritual_medicine' THEN 'consumable_delivery' WHEN 'cultivation_resource' THEN 'consumable_delivery'
   WHEN 'intrinsic_ability' THEN 'permanent_enhancement' WHEN 'general_talent' THEN 'permanent_enhancement' WHEN 'inherent_resilience' THEN 'permanent_enhancement' WHEN 'cultivation_physique' THEN 'permanent_enhancement'
   WHEN 'access' THEN 'access_entitlement' WHEN 'trade_rights' THEN 'access_entitlement' WHEN 'martial_service' THEN 'independent_service_or_introduction' WHEN 'professional_services' THEN 'independent_service_or_introduction' WHEN 'spiritual_companion' THEN 'nonliving_agent_delivery'
   ELSE 'item_delivery' END;
  effect_text:='Synthetic distinct '||cat||' effect at generated grade '||ri||' for '||g.credit_id::text;
  spec:=jsonb_build_object('name','Synthetic generated '||cat,'effect',effect_text,'scope','synthetic category-scoped test','limits','actual typed test fixture only','duration','durable unless consumed','adapter',a,'portions','1','mechanical_effects','[]'::jsonb,'activation',CASE WHEN a IN('mastery_entitlement','method_entitlement') THEN 'direct_comprehension' WHEN a IN('consumable_delivery','permanent_enhancement') THEN 'voluntary' ELSE 'delivery' END);
  IF a='mastery_entitlement' THEN spec:=spec||jsonb_build_object('minimum_rank',least(9,ri+4)::text);END IF;
  IF a='method_entitlement' THEN spec:=spec||jsonb_build_object('method_terms',jsonb_build_object('efficiency','2','capacity','2','recovery','1','purification','1','passive_fraction','0','min_realm','1','max_realm','2','basis','synthetic generated method'));END IF;
  IF a='consumable_delivery' THEN
   spec:=jsonb_set(spec,'{portions}','"2"');
   IF cat='medicine' THEN spec:=spec||jsonb_build_object('remedy','ordinary');END IF;
   IF cat='cultivation_resource' THEN spec:=jsonb_set(spec,'{mechanical_effects}',jsonb_build_array(jsonb_build_object('domain','work','target','cultivation','operation','add','value','100')));END IF;
  END IF;
  IF a='permanent_enhancement' AND g.terms->>'theme'='personal_enhancement' THEN spec:=jsonb_set(spec,'{mechanical_effects}',jsonb_build_array(jsonb_build_object('domain','affinity','target','learning','operation','multiply','value','2')));END IF;
  IF a='currency_delivery' THEN
   curr:=CASE WHEN cat='spiritual_currency' THEN 'SH' ELSE 'CR' END;spec:=spec||jsonb_build_object('denomination',curr,'amount','1000');
   IF NOT EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=curr) THEN
    beneficiary:=gen_random_uuid();issuer:=gen_random_uuid();SELECT owner_id INTO STRICT issuer_owner FROM rpg_ledger.accounts WHERE id=(SELECT t.issuer FROM tycoon.treasury t WHERE t.currency='CR');
    e:=jsonb_build_array(pg_temp.e('ledger.account',jsonb_build_object('id',beneficiary,'owner_id',p,'denomination',curr,'label','synthetic award balance','nonnegative',true)),pg_temp.e('ledger.account',jsonb_build_object('id',issuer,'owner_id',issuer_owner,'denomination',curr,'label','synthetic issuer','nonnegative',false)),pg_temp.e('tycoon.recognize_currency',jsonb_build_object('beneficiary',beneficiary,'issuer',issuer)));
    PERFORM pg_temp.checked(pg_temp.req(e,ARRAY['ledger.account','tycoon.recognize_currency']));
   END IF;
   SELECT t.beneficiary INTO STRICT beneficiary FROM tycoon.treasury t WHERE t.currency=curr;before_balance:=tycoon.balance(beneficiary);
  END IF;
  -- Wrong adapter must fail before consuming or rewriting any grant.
  q:=pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.register_generated',jsonb_build_object('credit_id',g.credit_id,'specification',jsonb_set(spec,'{adapter}','"invalid"')))),ARRAY['tycoon.register_generated']);
  PERFORM pg_temp.reject(q);
  q:=pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.register_generated',jsonb_build_object('credit_id',g.credit_id,'specification',spec))),ARRAY['tycoon.register_generated']);
  IF registered_count=0 THEN
   PERFORM rpg.require(rpg.stage(q)->>'status'='pending' AND NOT EXISTS(SELECT 1 FROM tycoon.generated_spec WHERE credit_id=g.credit_id),'registration staging mutated content');
   rec:=rpg.apply_pending((q->>'installation_id')::uuid,(q->>'request_id')::uuid,rpg.digest(q));
   PERFORM rpg.require(rec->>'status'='committed' AND rpg.verify((q->>'installation_id')::uuid,(q->>'request_id')::uuid,rpg.digest(q))->>'status'='verified','interrupted registration exact verification');
  ELSE rec:=pg_temp.checked(q);END IF;registered_count:=registered_count+1;
  PERFORM rpg.require(rpg.commit(q)=rec AND (SELECT count(*) FROM tycoon.generated_spec WHERE credit_id=g.credit_id)=1,'exact registration replay');
  PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.register_generated',jsonb_build_object('credit_id',g.credit_id,'specification',jsonb_set(spec,'{name}','"different content"')))),ARRAY['tycoon.register_generated']));
  item:=gen_random_uuid();fact:=gen_random_uuid();skill:=NULL;asset:=NULL;delivery:=tycoon.id_for(g.credit_id,'delivery:1');
  scopes:=ARRAY['record.create','event.emit','tycoon.deliver'];
  IF a='title_delivery' THEN
   asset:=gen_random_uuid();
   e:=jsonb_build_array(pg_temp.entity(asset,CASE WHEN cat='enterprise' THEN 'tycoon.organization' ELSE 'tycoon.asset' END),pg_temp.record(item,'tycoon.asset_title',p,jsonb_build_object('asset_id',asset,'ownership_fraction','1','control',true,'description',effect_text,'denomination','CR')));
   scopes:=array_append(scopes,'entity.create');
  ELSE
   e:=jsonb_build_array(pg_temp.record(item,'tycoon.reward_instance',p,jsonb_build_object('credit_id',g.credit_id,'ordinal','1','entry_id',g.entry_id,'adapter',a,'description',effect_text,'basis','synthetic exact generated receipt')));
  END IF;
  IF a='mastery_entitlement' THEN
   skill:=gen_random_uuid();
   e:=e||jsonb_build_array(pg_temp.record(skill,'tycoon.skill',p,jsonb_build_object('canonical_key','synthetic.'||g.credit_id::text,'discipline','synthetic generated discipline','scope',effect_text,'basis','synthetic exact mastery')),pg_temp.e('tycoon.register_skill',jsonb_build_object('skill_id',skill)));
   scopes:=array_append(scopes,'tycoon.register_skill');
  END IF;
  e:=e||jsonb_build_array(pg_temp.e('event.emit',jsonb_build_object('id',fact,'type','tycoon.delivery_fact','visibility','private','data',jsonb_build_object('credit_id',g.credit_id,'ordinal','1','entry_id',g.entry_id,'actual_record',item,'skill_id',coalesce(skill::text,''),'basis','synthetic verified effect'))),pg_temp.e('tycoon.deliver',jsonb_build_object('fact_id',fact)));
  q:=pg_temp.req(e,scopes);
  IF delivered_count=0 THEN
   PERFORM rpg.require(rpg.stage(q)->>'status'='pending' AND NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery WHERE id=delivery),'delivery staging mutated reward');
   rec:=rpg.apply_pending((q->>'installation_id')::uuid,(q->>'request_id')::uuid,rpg.digest(q));
   PERFORM rpg.require(rec->>'status'='committed' AND rpg.verify((q->>'installation_id')::uuid,(q->>'request_id')::uuid,rpg.digest(q))->>'status'='verified','interrupted delivery exact verification');
  ELSE rec:=pg_temp.checked(q);END IF;delivered_count:=delivered_count+1;
  PERFORM rpg.require(rpg.commit(q)=rec AND EXISTS(SELECT 1 FROM tycoon.reward_delivery rd WHERE rd.id=delivery AND rd.actual_record=item AND rd.adapter_digest=tycoon.delivery_adapter_digest(g.entry_id)),'actual delivery replay and exact adapter identity');
  IF a='currency_delivery' THEN PERFORM rpg.require(tycoon.balance(beneficiary)=before_balance+1000 AND EXISTS(SELECT 1 FROM tycoon.generated_currency WHERE delivery_id=delivery),'actual exact currency award');
  ELSIF a='title_delivery' AND cat='enterprise' THEN PERFORM rpg.require(tycoon.fraction_at(asset,p,(SELECT revision FROM rpg.installation))=1,'actual organization ownership');
  ELSIF a='title_delivery' THEN PERFORM rpg.require((tycoon.title_at(asset,(SELECT revision FROM rpg.installation))).to_owner=p,'actual asset ownership');
  ELSIF a='method_entitlement' THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.cultivation_method WHERE id=item AND principal=p),'actual method comprehension');
  ELSIF a='mastery_entitlement' THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.mastery_award WHERE skill_id=skill),'actual direct mastery');
  ELSIF a IN('permanent_enhancement','consumable_delivery') THEN
   outcome:=gen_random_uuid();actfact:=gen_random_uuid();
   e:=jsonb_build_array(pg_temp.record(outcome,'tycoon.knowledge',p,jsonb_build_object('subject_id',p,'claim',effect_text||' | synthetic actual compatible outcome','source','system.reward:'||delivery::text,'confidence','verified','disclosed_tick','0')),pg_temp.e('event.emit',jsonb_build_object('id',actfact,'type','tycoon.activation_fact','visibility','private','data',jsonb_build_object('delivery_id',delivery,'entry_id',g.entry_id,'consent',true,'skill_id','','basis','synthetic voluntary activation','outcome_id',outcome))),pg_temp.e('tycoon.activate',jsonb_build_object('fact_id',actfact)));
   scopes:=ARRAY['record.create','event.emit','tycoon.activate'];
   IF cat='medicine' THEN
    -- A remedy requires the real condition transition in the same commit, not a narrative claim.
    e:=jsonb_build_array(e->1,e->2)||pg_temp.fact_effect(gen_random_uuid(),'tycoon.condition_fact','tycoon.condition_record',jsonb_build_object('principal',p,'kind','remedy','prior_id',(SELECT id FROM tycoon.condition_step ORDER BY revision DESC LIMIT 1),'label','healthy','symptom','','ordinary',false,'from_tick','0','treatment_id','','activation_fact',actfact,'conflict_id','','consent',true,'basis','synthetic actual ordinary remedy'),0);
    e:=jsonb_set(e,'{0,args,data}',(e#>'{0,args,data}')-'outcome_id');
    scopes:=ARRAY['event.emit','tycoon.activate','tycoon.condition_record'];
   END IF;
   PERFORM pg_temp.reject(pg_temp.req(jsonb_set(e,CASE WHEN cat='medicine' THEN '{0,args,data,consent}'::text[] ELSE '{1,args,data,consent}'::text[] END,'false'),scopes));
   q:=pg_temp.req(e,scopes);rec:=pg_temp.checked(q);activated_count:=activated_count+1;
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.reward_activation WHERE delivery_id=delivery) AND rpg.commit(q)=rec,'actual voluntary activation and replay');
   IF a='consumable_delivery' THEN PERFORM rpg.require(tycoon.material_remaining(delivery,(SELECT revision FROM rpg.installation))=1,'exact remaining material portion');END IF;
  END IF;
 END LOOP;
 SELECT * INTO STRICT f FROM rpg.installation;
 PERFORM rpg.require(registered_count=delivered_count AND delivered_count+(SELECT count(*) FROM tycoon.generator_grant WHERE attribute_name IS NOT NULL)=9  AND (SELECT count(*) FROM rpg.draws)=initial_draws,'all genuine awakening awards settled exactly once without further RNG');
 RAISE NOTICE 'v2 generated rewards registered=% delivered=% voluntarily activated=%; all nine targeted fixture rewards settled',registered_count,delivered_count,activated_count;
END $$;


DO $$
DECLARE p uuid;method_ref uuid;act uuid;f uuid;v jsonb;q jsonb;b jsonb;a jsonb;old_work numeric;new_work numeric;target bigint;personal uuid;vendor uuid:=gen_random_uuid();acct uuid:=gen_random_uuid();bal numeric;
BEGIN
 SELECT principal INTO STRICT p FROM tycoon.authority;
 PERFORM rpg.require(tycoon.condition_at((SELECT revision+1 FROM rpg.installation))->>'label'='healthy','actual remedy condition transition');
 -- Regression of the changed controlled-ledger verifier: generated cash is not expenditure.
 SELECT beneficiary INTO STRICT personal FROM tycoon.treasury WHERE currency='CR';
 bal:=tycoon.balance(personal);
 PERFORM rpg.require(bal=1000 AND NOT EXISTS(SELECT 1 FROM tycoon.finance),'currency award exact and no fabricated rebate');
 PERFORM pg_temp.checked(pg_temp.req(jsonb_build_array(pg_temp.entity(vendor,'tycoon.organization'),pg_temp.account(acct,vendor,true)),ARRAY['entity.create','ledger.account']));
 PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.transfer(personal,acct,'100')),ARRAY['ledger.transfer']));
 PERFORM pg_temp.checked(pg_temp.req(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,acct,'100','external'),ARRAY['event.emit','record.create','tycoon.payment']));
 PERFORM rpg.require(tycoon.balance(personal)=bal+100 AND tycoon.balance(acct)=100 AND EXISTS(SELECT 1 FROM tycoon.finance WHERE kind='payment' AND eligible AND amount=100 AND gross_rebate=200 AND net_system=200),'ordinary payment and exact rebate after generated currency award');
 RAISE NOTICE 'ordinary finance regression passed; raw controlled transfer rejected';
 SELECT id INTO STRICT method_ref FROM tycoon.cultivation_method;
 SELECT ra.id INTO STRICT act FROM tycoon.reward_activation ra JOIN tycoon.reward_delivery rd ON rd.id=ra.delivery_id JOIN tycoon.generator_grant gg ON gg.credit_id=rd.credit_id WHERE gg.terms->>'category'='cultivation_resource';
 v:=jsonb_build_object('principal',p,'kind','initiate','method_id',method_ref,'from_tick','0','to_tick','1','engaged','1','details',jsonb_build_object('density','1','consent',true),'basis','synthetic voluntary initiation','compatibility','');
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.fact_effect(gen_random_uuid(),'tycoon.cultivation_fact','tycoon.cultivate',v,1),ARRAY['event.emit','tycoon.cultivate','time.advance'],1));
 b:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),1);
 v:=jsonb_build_object('principal',p,'kind','assimilate','method_id',method_ref,'from_tick','1','to_tick','1','engaged','0','details',jsonb_build_object('activation_id',act),'basis','synthetic actual assimilation','compatibility','');
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.fact_effect(gen_random_uuid(),'tycoon.cultivation_fact','tycoon.cultivate',v,1),ARRAY['event.emit','tycoon.cultivate'],1));
 a:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),1);
 old_work:=((b->>'stage')::integer-1)*tycoon.stage_work_n(1)+(b->>'work_n')::numeric;
 new_work:=((a->>'stage')::integer-1)*tycoon.stage_work_n(1)+(a->>'work_n')::numeric;
 PERFORM rpg.require(new_work-old_work=100*12000,'actual exact generated resource assimilation');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.fact_effect(gen_random_uuid(),'tycoon.cultivation_fact','tycoon.cultivate',v,1),ARRAY['event.emit','tycoon.cultivate'],1));
 target:=(SELECT tycoon.day_tick(anchor,1) FROM tycoon.origin);
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',target)),ARRAY['time.advance','tycoon.daily'],target));
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.day_receipt WHERE tick=target AND luck=tycoon.generator_luck(target,(SELECT revision FROM rpg.installation),operation_id,id)) AND EXISTS(SELECT 1 FROM tycoon.entitlement WHERE source_kind='daily' AND tick=target),'actual daily cadence with new Luck');
 RAISE NOTICE 'targeted actual remedy, exact resource assimilation, duplicate-use rejection and daily cadence passed';
END $$;
