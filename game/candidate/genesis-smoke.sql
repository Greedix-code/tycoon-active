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
  RAISE EXCEPTION 'synthetic genesis fixture rollback' USING ERRCODE='PZ019';
 EXCEPTION WHEN SQLSTATE 'PZ019' THEN NULL;
 END;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.installation) AND NOT EXISTS(SELECT 1 FROM tycoon.genesis_receipt),'strict genesis fixture isolated and discarded');
END $$;
