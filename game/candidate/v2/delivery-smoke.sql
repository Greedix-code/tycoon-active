-- Synthetic specifications for actual genuine rolled categories, not a production item pool.
-- All nine opening grants retained; no rerolls or forced outcomes.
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
  rec:=pg_temp.checked(q);registered_count:=registered_count+1;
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
  q:=pg_temp.req(e,scopes);rec:=pg_temp.checked(q);delivered_count:=delivered_count+1;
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
   PERFORM pg_temp.reject(pg_temp.req(jsonb_set(e,'{1,args,data,consent}','false'),scopes));
   q:=pg_temp.req(e,scopes);rec:=pg_temp.checked(q);activated_count:=activated_count+1;
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.reward_activation WHERE delivery_id=delivery) AND rpg.commit(q)=rec,'actual voluntary activation and replay');
   IF a='consumable_delivery' THEN PERFORM rpg.require(tycoon.material_remaining(delivery,(SELECT revision FROM rpg.installation))=1,'exact remaining material portion');END IF;
  END IF;
 END LOOP;
 SELECT * INTO STRICT f FROM rpg.installation;
 PERFORM rpg.require(registered_count=delivered_count AND delivered_count+(SELECT count(*) FROM tycoon.generator_grant WHERE attribute_name IS NOT NULL)=9 AND (tycoon.read_opening(f.id,f.revision,f.context_epoch,f.config_digest)->>'undelivered_awakening_draws')::integer=0 AND (SELECT count(*) FROM rpg.draws)=initial_draws,'all genuine awakening awards settled exactly once without further RNG');
 RAISE NOTICE 'v2 generated rewards registered=% delivered=% voluntarily activated=%; all nine awakening rewards settled',registered_count,delivered_count,activated_count;
END $$;
