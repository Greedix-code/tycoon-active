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
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.origin); t bigint:=(SELECT tick FROM rpg.installation); c record; grant_row tycoon.reward_grant%ROWTYPE; map jsonb; actual_id uuid; asset_id uuid; skill_ref uuid; delivery_fact uuid; activation_fact uuid; delivery_ref uuid; effects jsonb; q jsonb; receipt jsonb; count_delivered integer:=0; count_activated integer:=0; checks integer:=0; act_scopes text[]:=ARRAY['event.emit','tycoon.activate']; expected_effects integer; attr text; base_value numeric; projected numeric;
BEGIN
 -- Genuine additional draws; neither seed nor result is controlled by tests.
 SELECT jsonb_agg(pg_temp.at_effect('tycoon.draw',jsonb_build_object('credit_id',e.id),t) ORDER BY e.ordinal) INTO effects FROM tycoon.entitlement e WHERE e.source_kind='awakening' AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant g WHERE g.credit_id=e.id);
 PERFORM pg_temp.checked(pg_temp.time_req(effects,ARRAY['tycoon.draw'],t));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.reward_grant)=9,'genuine awakening grant cardinality');checks:=checks+1;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.adapter_catalog a CROSS JOIN LATERAL jsonb_array_elements(a.doc->'entries') x)=162,'complete adapter registry');checks:=checks+1;
 FOR grant_row IN SELECT * FROM tycoon.reward_grant ORDER BY rarity_index LOOP
  map:=tycoon.adapter_for(grant_row.entry_id); actual_id:=gen_random_uuid(); skill_ref:=NULL; delivery_fact:=gen_random_uuid(); effects:='[]';
  IF map?'minimum_rank' THEN
   skill_ref:=gen_random_uuid();
   effects:=effects||jsonb_build_array(pg_temp.record(skill_ref,'tycoon.skill',p,jsonb_build_object('canonical_key','synthetic.reward.'||replace(skill_ref::text,'-',''),'discipline','synthetic distinct specialty','scope','synthetic actual reward mastery scope','basis','verified reward evidence')),pg_temp.e('tycoon.register_skill',jsonb_build_object('skill_id',skill_ref)));
  END IF;
  IF map->>'adapter'='title_delivery' THEN
   asset_id:=gen_random_uuid(); effects:=effects||jsonb_build_array(pg_temp.entity(asset_id,'tycoon.asset'),pg_temp.record(actual_id,'tycoon.asset_title',p,jsonb_build_object('asset_id',asset_id,'ownership_fraction','1','control',true,'description','synthetic actual title','denomination','CR')));
  ELSE
   effects:=effects||jsonb_build_array(pg_temp.record(actual_id,'tycoon.reward_instance',p,jsonb_build_object('credit_id',grant_row.credit_id,'ordinal','1','entry_id',grant_row.entry_id,'adapter',map->>'adapter','description','synthetic actual reward instance','basis','synthetic verified identity')));
  END IF;
  effects:=pg_temp.retime(effects,t);
  effects:=effects||jsonb_build_array(pg_temp.delivery_fact(delivery_fact,grant_row.credit_id,1,grant_row.entry_id,actual_id,CASE WHEN map->>'adapter'='mastery_entitlement' AND right(grant_row.entry_id,2)='-A' THEN skill_ref::text ELSE '' END,t),pg_temp.at_effect('tycoon.deliver',jsonb_build_object('fact_id',delivery_fact),t));
  q:=pg_temp.time_req(effects,ARRAY['entity.create','record.create','tycoon.register_skill','event.emit','tycoon.deliver'],t);
  receipt:=pg_temp.checked(q);
  delivery_ref:=tycoon.id_for(grant_row.credit_id,'delivery:1'); count_delivered:=count_delivered+1;
  PERFORM rpg.require(rpg.commit(q)=receipt AND EXISTS(SELECT 1 FROM tycoon.reward_delivery d WHERE d.id=delivery_ref AND d.actual_record=actual_id),'delivery replay/actual identity');
  PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.deliver',jsonb_build_object('fact_id',delivery_fact),t)),ARRAY['tycoon.deliver'],t));
  checks:=checks+1;
  IF map->>'adapter'='mastery_entitlement' AND right(grant_row.entry_id,2)='-A' THEN
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.delivery_id=delivery_ref AND a.mode='direct_mastery') AND tycoon.rank_at(tycoon.work_fixed('learning',tycoon.prior_numerator('learning',skill_ref::text,(SELECT revision+1 FROM rpg.installation))))>=(map->>'minimum_rank')::integer,'direct mastery delivery');
   count_activated:=count_activated+1;
  ELSIF map->>'adapter'='method_entitlement' AND right(grant_row.entry_id,2)='-A' THEN
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.method_comprehension mc WHERE mc.delivery_id=delivery_ref AND mc.activation_id IS NULL AND mc.terms IS NOT DISTINCT FROM tycoon.reward_method_terms(grant_row.entry_id)),'direct method comprehension on actual delivery');checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),delivery_ref,grant_row.entry_id,true,'',t),act_scopes,t));
  ELSIF tycoon.catalog_entry(grant_row.entry_id)->>'family'='material' AND NOT tycoon.material_quantitative(grant_row.entry_id) THEN
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),delivery_ref,grant_row.entry_id,true,'',t),act_scopes,t));
   PERFORM rpg.require(tycoon.material_remaining(delivery_ref,(SELECT revision FROM rpg.installation))=tycoon.portion_count(grant_row.entry_id),'unsupported qualitative use preserves genuine stock');checks:=checks+1;
  ELSIF map->>'adapter' IN ('permanent_enhancement','consumable_delivery','mastery_entitlement','method_entitlement') THEN
   PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.delivery_id=delivery_ref),'delivery forced activation');
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),delivery_ref,grant_row.entry_id,false,coalesce(skill_ref::text,''),t),act_scopes,t));
   IF right(grant_row.entry_id,2)='-B' AND map->>'adapter' IN('method_entitlement','mastery_entitlement') THEN
    DECLARE learner uuid:=gen_random_uuid();outcome uuid:=gen_random_uuid();fid uuid:=gen_random_uuid();transfer_q jsonb;old_ap numeric:=tycoon.ap_total((SELECT revision FROM rpg.installation)); 
    BEGIN
     PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.entity(learner,'tycoon.actor')),t),ARRAY['entity.create'],t));
     transfer_q:=pg_temp.time_req(pg_temp.qualitative_effects(fid,delivery_ref,grant_row.entry_id,learner,outcome,t,false),ARRAY['record.create','event.emit','tycoon.activate'],t);
     PERFORM pg_temp.reject(transfer_q);
     transfer_q:=pg_temp.time_req(pg_temp.qualitative_effects(fid,delivery_ref,grant_row.entry_id,learner,outcome,t),ARRAY['record.create','event.emit','tycoon.activate'],t);
     PERFORM pg_temp.checked(transfer_q);
     PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.records WHERE id=outcome AND entity_id=learner) AND EXISTS(SELECT 1 FROM tycoon.reward_activation WHERE delivery_id=delivery_ref AND fact_id=fid) AND tycoon.ap_total((SELECT revision FROM rpg.installation))=old_ap AND (map->>'adapter'<>'method_entitlement' OR EXISTS(SELECT 1 FROM tycoon.method_comprehension WHERE delivery_id=delivery_ref AND principal=learner AND method_id=outcome)),'exact willing NPC learner outcome and no personal AP');
     PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.qualitative_effects(gen_random_uuid(),delivery_ref,grant_row.entry_id,learner,gen_random_uuid(),t),ARRAY['record.create','event.emit','tycoon.activate'],t));
     RAISE NOTICE 'T20 genuine transferable learner checks=3 passed; consent, actual durable effect, no duplicated consumption or personal AP'; 
     RAISE EXCEPTION 'discard isolated transfer fixture' USING ERRCODE='PZ020';
    EXCEPTION WHEN SQLSTATE 'PZ020' THEN NULL;END;
   END IF;
   activation_fact:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.activation_effects(activation_fact,delivery_ref,grant_row.entry_id,true,coalesce(skill_ref::text,''),t),act_scopes,t);
   receipt:=pg_temp.checked(q); count_activated:=count_activated+1;
   PERFORM rpg.require(rpg.commit(q)=receipt AND EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.delivery_id=delivery_ref),'voluntary activation replay');
   PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.activate',jsonb_build_object('fact_id',activation_fact),t)),ARRAY['tycoon.activate'],t));
   IF map->>'adapter'='method_entitlement' THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.method_comprehension mc WHERE mc.delivery_id=delivery_ref AND mc.activation_id IS NOT NULL),'voluntary actual method comprehension');checks:=checks+1;END IF;
   IF tycoon.catalog_entry(grant_row.entry_id)->>'family'='material' THEN PERFORM rpg.require(tycoon.material_remaining(delivery_ref,(SELECT revision FROM rpg.installation))=tycoon.portion_count(grant_row.entry_id)-1,'exact remaining material stock');checks:=checks+1;END IF;
   checks:=checks+1;
  ELSE
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),delivery_ref,grant_row.entry_id,true,'',t),act_scopes,t));
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.reward_delivery)=count_delivered AND (SELECT count(*) FROM tycoon.reward_activation)=count_activated,'delivery/activation cardinality');checks:=checks+1;
 SELECT coalesce(sum(jsonb_array_length(tycoon.adapter_for(a.entry_id)->'mechanical_effects')),0) INTO expected_effects FROM tycoon.reward_activation a;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.reward_effect)=expected_effects,'complete exact effect rows');checks:=checks+1;
 -- Independent projection formula from persisted source facts, no arbitrary stat minting.
 FOREACH attr IN ARRAY ARRAY['STR','CON'] LOOP
  base_value:=101+tycoon.effect_total('base',attr,'add',(SELECT revision+1 FROM rpg.installation),t);
  projected:=base_value*tycoon.effect_total('modifier',attr,'multiply',(SELECT revision+1 FROM rpg.installation),t);
  PERFORM rpg.require(tycoon.attribute_at(attr,(SELECT revision+1 FROM rpg.installation),t)=projected,'effect projection');
 END LOOP;
 checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.reward_delivery','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.apply_adapter(jsonb,uuid,uuid,text,uuid)','EXECUTE'),'private reward effect authority');checks:=checks+1;
 RAISE NOTICE 'candidate reward checks=% passed; % genuine deliveries reviewed; no private details emitted',checks,count_delivered;
END $$;
