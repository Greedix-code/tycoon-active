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

-- Independent strict opening fixture; all state is rolled back before legacy component fixtures.
DO $$
DECLARE inst uuid:=gen_random_uuid();p uuid:=gen_random_uuid();assistant uuid:=gen_random_uuid();issuer uuid:=gen_random_uuid();personal uuid:=gen_random_uuid();mint uuid:=gen_random_uuid();
 employer uuid:=gen_random_uuid();office uuid:=gen_random_uuid();home uuid:=gen_random_uuid();context_ref uuid:=gen_random_uuid();
 profile uuid:=gen_random_uuid();assistant_profile uuid:=gen_random_uuid();intro uuid:=gen_random_uuid();recall uuid:=gen_random_uuid();skill uuid:=gen_random_uuid();cash_fact uuid:=gen_random_uuid();gen_fact uuid:=gen_random_uuid();
 m jsonb;q jsonb;receipt jsonb;effects jsonb;scopes text[];cap_fact uuid:=gen_random_uuid();cap_result uuid:=gen_random_uuid();cap_effects jsonb;cap_scopes text[]:=ARRAY['record.create','event.emit','tycoon.use_capability'];v jsonb;f rpg.installation%ROWTYPE;report jsonb;checks integer:=0;n integer;
BEGIN
 m:=(SELECT doc FROM candidate_manifest);
 m:=jsonb_set(jsonb_set(jsonb_set(m,'{modules,tycoon,config,anchor}',to_jsonb('2146-05-09T16:40:00'::text)),'{modules,tycoon,config,base_attributes}','{"STR":"91","AGI":"96","CON":"89","INT":"111","COM":"105","PER":"101","SPI":"108","CHA":"92","LUCK":"100"}'),'{modules,tycoon,config,genesis_required}','true');
 BEGIN
  PERFORM rpg.initialize(inst,m,'synthetic strict genesis');
  PERFORM rpg.set_lifecycle(inst,0,0,'design','testing','synthetic',gen_random_uuid());
  PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.entity(p,'tycoon.actor')),ARRAY['entity.create']));checks:=checks+1;
  effects:=jsonb_build_array(pg_temp.entity(p,'tycoon.actor'),pg_temp.entity(assistant,'tycoon.actor'),pg_temp.entity(issuer,'tycoon.organization'),pg_temp.entity(employer,'tycoon.organization'),pg_temp.entity(office,'tycoon.place'),pg_temp.entity(home,'tycoon.place'),pg_temp.account(personal,p,true),pg_temp.account(mint,issuer,false),
   pg_temp.e('tycoon.establish',jsonb_build_object('principal',p,'treasuries',jsonb_build_array(jsonb_build_object('beneficiary',personal,'issuer',mint)))),
   pg_temp.e('tycoon.system_start','{}'),pg_temp.e('tycoon.progress_start','{}'),
   pg_temp.record(profile,'tycoon.character',p,jsonb_build_object('display_name','synthetic principal','age',21,'condition','impaired','appearance','ordinary','summary','synthetic ordinary employee')),
   pg_temp.record(assistant_profile,'tycoon.character',assistant,jsonb_build_object('display_name','synthetic assistant','age',27,'condition','healthy','appearance','professional','summary','synthetic independent professional')),
   pg_temp.record(intro,'tycoon.assistant_introduction',p,jsonb_build_object('assistant_id',assistant,'gender','female','exceptionally_competent',true,'loyal',true,'independent_judgment',true,'professional_identity_verified',true,'mandate_inferred',false,'personal_commitment_inferred',false,'contact_route','synthetic verified contact','professional_scope','synthetic operations and research','basis','synthetic actual identity and professional introduction')),
   pg_temp.record(recall,'tycoon.knowledge',p,jsonb_build_object('subject_id',p,'claim','synthetic limited breath and vessel concepts','source','synthetic opening recall','confidence','limited_conceptual_recall','disclosed_tick','0')),
   pg_temp.record(skill,'tycoon.skill',p,jsonb_build_object('canonical_key','opening.office','discipline','ordinary office practice','scope','ordinary operations','basis','synthetic ordinary experience')),
   pg_temp.e('tycoon.register_skill',jsonb_build_object('skill_id',skill)),
   pg_temp.record(context_ref,'tycoon.opening_context',p,jsonb_build_object('employer_id',employer,'workplace_id',office,'residence_id',home,'occupation','synthetic junior operations','employment','employed','residence_type','rented','rent_status','prepaid_current_period','resignation_inferred',false,'confrontation_inferred',false,'basis','synthetic ordinary starting context')),
   pg_temp.e('event.emit',jsonb_build_object('id',cash_fact,'type','tycoon.opening_cash_fact','visibility','private','data',jsonb_build_object('principal',p,'basis','synthetic authorized System grant'))),pg_temp.e('tycoon.opening_cash',jsonb_build_object('fact_id',cash_fact)));
  FOR n IN 1..9 LOOP effects:=effects||jsonb_build_array(pg_temp.e('tycoon.draw',jsonb_build_object('credit_id',tycoon.id_for(p,'entitlement:awakening:'||n))));END LOOP;
  v:=jsonb_build_object('principal',p,'assistant',assistant,'profile_id',profile,'assistant_profile_id',assistant_profile,'introduction_id',intro,'recall_id',recall,'skill_id',skill,'context_id',context_ref,'basis','synthetic complete opening fact');
  effects:=effects||jsonb_build_array(pg_temp.e('event.emit',jsonb_build_object('id',gen_fact,'type','tycoon.genesis_fact','visibility','private','data',v)),pg_temp.e('tycoon.finish_genesis',jsonb_build_object('fact_id',gen_fact)));
  scopes:=ARRAY['entity.create','ledger.account','record.create','event.emit','tycoon.establish','tycoon.system_start','tycoon.progress_start','tycoon.register_skill','tycoon.opening_cash','tycoon.draw','tycoon.finish_genesis','tycoon.genesis'];
  PERFORM pg_temp.reject(pg_temp.req(effects,array_remove(scopes,'tycoon.genesis')));checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.req(effects- (jsonb_array_length(effects)-3),scopes));checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.req(effects- (jsonb_array_length(effects)-1),scopes));checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.req(jsonb_set(effects,ARRAY[(SELECT (ord-1)::text FROM jsonb_array_elements(effects) WITH ORDINALITY e(value,ord) WHERE value#>>'{args,type}'='tycoon.opening_context'),'args','data','resignation_inferred'],'true'),scopes));checks:=checks+1;
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM rpg.draws) AND NOT EXISTS(SELECT 1 FROM tycoon.authority),'incomplete or unauthorized genesis fully rolled back');checks:=checks+1;
  q:=pg_temp.req(effects,scopes);receipt:=pg_temp.checked(q);
  SELECT * INTO STRICT f FROM rpg.installation;
  PERFORM rpg.require(f.tick=0 AND tycoon.balance(personal)=112600 AND (SELECT count(*) FROM rpg_ledger.transfers)=2 AND (SELECT count(*) FROM tycoon.genesis_receipt)=1 AND rpg.commit(q)=receipt,'exact ordinary and System opening funding and retry');checks:=checks+1;
  PERFORM rpg.require((SELECT count(*) FROM tycoon.reward_grant)=9 AND (SELECT count(*) FROM rpg.draws)=27 AND (SELECT count(*) FROM tycoon.entitlement)=9 AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt),'all genuine opening draws and no elapsed day');checks:=checks+1;
  PERFORM rpg.require(tycoon.attribute_at('STR',f.revision+1,0)=91 AND tycoon.attribute_at('LUCK',f.revision+1,0)=100 AND tycoon.cultivation_at(f.revision+1,0)=tycoon.cultivation_empty() AND NOT EXISTS(SELECT 1 FROM tycoon.control) AND NOT EXISTS(SELECT 1 FROM rpg.records WHERE type='tycoon.mandate'),'actual ordinary attributes, no invented cultivation, enterprise or mandate');checks:=checks+1;
  report:=tycoon.read_opening(f.id,f.revision,f.context_epoch,f.config_digest);
  PERFORM rpg.require(report->>'status'='initialized' AND report->>'undelivered_awakening_draws'='9' AND report#>>'{assistant,display_name}'='synthetic assistant' AND report#>>'{assistant,contact_route}'='synthetic verified contact' AND report#>>'{ordinary_context,rent_status}'='prepaid_current_period' AND report#>>'{ordinary_context,employment}'='employed' AND position(assistant::text in report::text)=0 AND position('loyal' in report::text)=0,'actual assistant contact, no private belief or inferred authority disclosure');checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.finish_genesis',jsonb_build_object('fact_id',gen_fact))),scopes));checks:=checks+1;
  -- Actual stage-one appraisal of existing recall, and locked higher capability rejection.
  cap_effects:=jsonb_build_array(pg_temp.record(cap_result,'tycoon.knowledge',p,jsonb_build_object('subject_id',p,'claim','synthetic bounded appraisal of existing information','source','system.capability:'||cap_fact::text,'confidence','limited','disclosed_tick','0')),pg_temp.e('event.emit',jsonb_build_object('id',cap_fact,'type','tycoon.capability_fact','visibility','private','data',jsonb_build_object('principal',p,'kind','appraisal','inputs',jsonb_build_array(recall),'workspace_id','','output_id',cap_result,'consent',true,'safe',true,'basis','synthetic actual local evidence'))),pg_temp.e('tycoon.use_capability',jsonb_build_object('fact_id',cap_fact)));
  PERFORM pg_temp.reject(pg_temp.req(jsonb_set(cap_effects,'{1,args,data,kind}','"remote_analysis"'),cap_scopes));checks:=checks+1;
  PERFORM pg_temp.checked(pg_temp.req(cap_effects,cap_scopes));
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use WHERE id=cap_fact AND output_id=cap_result AND stage=1 AND kind='appraisal') AND (SELECT tick FROM rpg.installation)=0,'actual stage-one appraisal, no inferred evolution or time passage');checks:=checks+1;
  RAISE NOTICE 'candidate strict genesis checks=% passed; nine genuine opening draws and guaranteed introduction; report bytes=%',checks,octet_length(report::text);
 END;
END $$;

CREATE ROLE candidate_untrusted NOLOGIN;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.origin);g tycoon.reward_grant%ROWTYPE;a jsonb;aid uuid;rid uuid;sid uuid;fid uuid;effects jsonb;q jsonb;r jsonb;ordinal_value integer;actual_count integer:=0;expected_count integer;f rpg.installation%ROWTYPE;report jsonb;opening_report jsonb;org_count integer:=0;merchant uuid:=gen_random_uuid();merchant_account uuid:=gen_random_uuid();personal uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');before_cash numeric;checks integer:=0;asset_kind text;
BEGIN
 SELECT sum(quantity) INTO expected_count FROM tycoon.reward_grant;
 FOR g IN SELECT * FROM tycoon.reward_grant ORDER BY credit_id LOOP
  a:=tycoon.adapter_for(g.entry_id);
  FOR ordinal_value IN 1..g.quantity LOOP
   aid:=gen_random_uuid();rid:=gen_random_uuid();fid:=gen_random_uuid();sid:=NULL;effects:='[]';
   IF a?'minimum_rank' THEN
    sid:=gen_random_uuid();
    effects:=effects||jsonb_build_array(pg_temp.record(sid,'tycoon.skill',p,jsonb_build_object('canonical_key','synthetic.opening.'||replace(sid::text,'-',''),'discipline','synthetic specialty','scope','synthetic actual reward mastery scope','basis','verified reward evidence')),pg_temp.e('tycoon.register_skill',jsonb_build_object('skill_id',sid)));
   END IF;
   IF a->>'adapter'='title_delivery' THEN
    -- Exercise ordinary title or actual organization reward only when genuinely drawn.
    asset_kind:=CASE WHEN tycoon.catalog_entry(g.entry_id)->>'family'='asset' AND EXISTS(SELECT 1 FROM jsonb_array_elements((SELECT doc->'entries' FROM tycoon.catalog)) x WHERE x->>'id'=g.entry_id AND x::text~*'organization|company|enterprise|business') THEN 'tycoon.organization' ELSE 'tycoon.asset' END;
    effects:=effects||jsonb_build_array(pg_temp.entity(aid,asset_kind),pg_temp.record(rid,'tycoon.asset_title',p,jsonb_build_object('asset_id',aid,'ownership_fraction','1','control',true,'description','synthetic actual reward title','denomination','CR')));
   ELSE
    effects:=effects||jsonb_build_array(pg_temp.record(rid,'tycoon.reward_instance',p,jsonb_build_object('credit_id',g.credit_id,'ordinal',ordinal_value::text,'entry_id',g.entry_id,'adapter',a->>'adapter','description','synthetic actual reward instance','basis','synthetic actual fulfillment')));
   END IF;
   effects:=effects||jsonb_build_array(pg_temp.e('event.emit',jsonb_build_object('id',fid,'type','tycoon.delivery_fact','visibility','private','data',jsonb_build_object('credit_id',g.credit_id,'ordinal',ordinal_value::text,'entry_id',g.entry_id,'actual_record',rid,'skill_id',CASE WHEN a->>'adapter'='mastery_entitlement' AND right(g.entry_id,2)='-A' THEN sid::text ELSE '' END,'basis','synthetic actual fulfillment'))),pg_temp.e('tycoon.deliver',jsonb_build_object('fact_id',fid)));
   q:=pg_temp.req(effects,ARRAY['entity.create','record.create','tycoon.register_skill','event.emit','tycoon.deliver']);
   r:=pg_temp.checked(q);
   PERFORM rpg.require(rpg.commit(q)=r AND EXISTS(SELECT 1 FROM tycoon.reward_delivery WHERE id=tycoon.id_for(g.credit_id,'delivery:'||ordinal_value) AND actual_record=rid),'actual delivered opening reward and exact retry');
   IF a->>'adapter'='title_delivery' AND asset_kind='tycoon.organization' THEN
    PERFORM rpg.require(tycoon.fraction_at(aid,p,(SELECT revision FROM rpg.installation))=1 AND tycoon.is_controlled(aid,p),'actual organization reward ownership');org_count:=org_count+1;
   END IF;
   actual_count:=actual_count+1;
  END LOOP;
 END LOOP;
 PERFORM rpg.require(actual_count=expected_count AND (SELECT count(*) FROM tycoon.reward_delivery)=expected_count AND (SELECT count(*) FROM rpg.draws)=27 AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt),'all actual opening reward units delivered, no redraw or day');checks:=checks+1;
 SELECT * INTO STRICT f FROM rpg.installation;opening_report:=tycoon.read_opening(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require(opening_report->>'undelivered_awakening_draws'='0' AND opening_report#>>'{ordinary_context,employment}'='employed' AND position('loyal' in opening_report::text)=0,'safe opening projection after all delivery');checks:=checks+1;
 before_cash:=tycoon.balance(personal);
 effects:=jsonb_build_array(pg_temp.entity(merchant,'tycoon.counterparty'),pg_temp.account(merchant_account,merchant,true))||pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,merchant_account,'25','external');
 q:=pg_temp.req(effects,ARRAY['entity.create','ledger.account','record.create','event.emit','tycoon.payment']);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(personal)=before_cash+25 AND tycoon.balance(merchant_account)=25 AND rpg.commit(q)=r AND (SELECT tick FROM rpg.installation)=0,'ordinary purchase one committed operation, exact 2x rebate, no artificial elapsed time');checks:=checks+1;
 SELECT * INTO STRICT f FROM rpg.installation;
 BEGIN
  PERFORM tycoon.read_opening(f.id,f.revision-1,f.context_epoch,f.config_digest);
  RAISE EXCEPTION 'stale opening context accepted' USING ERRCODE='PZ099';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;checks:=checks+1;
 PERFORM rpg.require(NOT has_schema_privilege('candidate_untrusted','tycoon','USAGE') AND NOT has_function_privilege('candidate_untrusted','tycoon.read_opening(uuid,bigint,bigint,text)','EXECUTE'),'private opening authority');checks:=checks+1;
 RAISE NOTICE 'strict opening integrated checks=% passed; delivered units=% expected=% genuine organization rewards=%; safe opening bytes=%; ordinary purchase commit bytes=%',checks,actual_count,expected_count,org_count,octet_length(opening_report::text),octet_length(r::text);
END $$;
