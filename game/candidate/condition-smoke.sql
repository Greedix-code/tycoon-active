-- Real condition transitions and precommitted conflicts in disposable synthetic component fixture.
CREATE FUNCTION pg_temp.health_effect(fid uuid,p uuid,kind_value text,prior uuid,label_value text,symptom text,ordinary boolean,ft bigint,t bigint,treatment text DEFAULT '',activation text DEFAULT '',conflict text DEFAULT '',consent boolean DEFAULT true) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.economic_fact(fid,'tycoon.condition_fact','tycoon.condition_record',jsonb_build_object('principal',p,'kind',kind_value,'prior_id',coalesce(prior::text,''),'label',label_value,'symptom',symptom,'ordinary',ordinary,'from_tick',ft::text,'treatment_id',treatment,'activation_fact',activation,'conflict_id',conflict,'consent',consent,'basis','synthetic actual condition evidence'),t)
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);start_t bigint;anchor timestamp:=(SELECT o.anchor FROM tycoon.origin o);
 prior uuid;fid uuid;v jsonb;state_value jsonb;f rpg.installation%ROWTYPE;report jsonb;checks integer:=0;q jsonb;receipt jsonb;gain numeric;duration bigint;
 g tycoon.reward_grant%ROWTYPE;stock tycoon.material_stock%ROWTYPE;credit uuid;did uuid;rid uuid;actid uuid;draw_count integer:=0;heals integer:=0;n integer;
 opponent uuid:=gen_random_uuid();assessment uuid;alt1 jsonb;alt2 jsonb;confid uuid;profile jsonb;enc text;draws_before bigint;cr tycoon.conflict_receipt%ROWTYPE;actual_power numeric;label_value text;tr uuid;rest_from bigint;
 sc text[]:=ARRAY['event.emit','tycoon.condition_record'];cc text[]:=ARRAY['event.emit','tycoon.resolve_conflict'];act text[]:=ARRAY['event.emit','tycoon.activate'];
BEGIN
 prior:=gen_random_uuid();
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.health_effect(prior,p,'assess',NULL,'healthy','',false,t,t),sc,t));
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.health_effect(gen_random_uuid(),p,'assess',prior,'healthy','',false,t,t),sc,t));checks:=checks+1;
 fid:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.health_effect(fid,p,'exposure',prior,'impaired','ordinary fatigue',true,t,t),sc,t));prior:=fid;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.health_effect(gen_random_uuid(),p,'rest',prior,'impaired','ordinary fatigue',true,t,t),sc,t));checks:=checks+1;
 -- One actual minute; use the same exact CON at interval start for expected recovery.
 start_t:=t;t:=t+1;gain:=tycoon.attribute_at('CON',(SELECT revision+1 FROM rpg.installation),start_t)/100;
 fid:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.health_effect(fid,p,'rest',prior,'impaired','ordinary fatigue',true,start_t,t),sc||ARRAY['time.advance'],t);receipt:=pg_temp.checked(q);prior:=fid;
 state_value:=tycoon.condition_at((SELECT revision+1 FROM rpg.installation));
 PERFORM rpg.require((CASE WHEN gain>=480 THEN state_value->>'label'='healthy' ELSE state_value->>'label'='impaired' AND (state_value->>'recovery_n')::numeric=gain END) AND rpg.commit(q)=receipt,'exact constitution-adjusted recovery and replay');checks:=checks+1;
 IF state_value->>'label'='impaired' THEN
  duration:=ceil((480-(state_value->>'recovery_n')::numeric)*100/tycoon.attribute_at('CON',(SELECT revision+1 FROM rpg.installation),t))::bigint;
  PERFORM rpg.require(tycoon.day_index(anchor,t)=tycoon.day_index(anchor,t+duration),'synthetic rest within current ordinary day');
  fid:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.health_effect(fid,p,'rest',prior,'impaired','ordinary fatigue',true,t,t+duration),sc||ARRAY['time.advance'],t+duration));prior:=fid;t:=t+duration;
 END IF;
 PERFORM rpg.require(tycoon.condition_at((SELECT revision+1 FROM rpg.installation))->>'label'='healthy','actual ordinary rest resolves impairment');checks:=checks+1;
 -- Genuine minor healing material; draw oldest available earned credits, no outcome forcing.
 WHILE draw_count<180 AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE entry_id IN('R5-1-A','R5-1-B')) LOOP
  SELECT e.id INTO credit FROM tycoon.entitlement e WHERE NOT EXISTS(SELECT 1 FROM tycoon.reward_grant x WHERE x.credit_id=e.id) ORDER BY e.tick,e.id LIMIT 1;
  EXIT WHEN credit IS NULL;
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.draw',jsonb_build_object('credit_id',credit),t)),ARRAY['tycoon.draw'],t));draw_count:=draw_count+1;
 END LOOP;
 SELECT * INTO g FROM tycoon.reward_grant WHERE entry_id IN('R5-1-A','R5-1-B') ORDER BY rarity_index LIMIT 1;
 IF FOUND THEN
  did:=tycoon.id_for(g.credit_id,'delivery:1');
  IF NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery WHERE id=did) THEN
   rid:=gen_random_uuid();fid:=gen_random_uuid();
   PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',rid,'type','tycoon.reward_instance','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('credit_id',g.credit_id,'ordinal','1','entry_id',g.entry_id,'adapter','consumable_delivery','description','synthetic actual healing material','basis','synthetic genuine grant fulfillment')),t),pg_temp.delivery_fact(fid,g.credit_id,1,g.entry_id,rid,'',t),pg_temp.at_effect('tycoon.deliver',jsonb_build_object('fact_id',fid),t)),ARRAY['record.create','event.emit','tycoon.deliver'],t));
  END IF;
  SELECT * INTO STRICT stock FROM tycoon.material_stock WHERE delivery_id=did;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,true,'',t),act,t));checks:=checks+1;
  FOR n IN 1..stock.portions LOOP
   fid:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.health_effect(fid,p,'exposure',prior,'impaired','ordinary fatigue',true,t,t),sc,t));prior:=fid;
   actid:=gen_random_uuid();fid:=gen_random_uuid();
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(actid,did,g.entry_id,false,'',t)||pg_temp.health_effect(fid,p,'remedy',prior,'healthy','',false,t,t,'',actid::text),sc||ARRAY['tycoon.activate'],t));checks:=checks+1;
   q:=pg_temp.time_req(pg_temp.activation_effects(actid,did,g.entry_id,true,'',t)||pg_temp.health_effect(fid,p,'remedy',prior,'healthy','',false,t,t,'',actid::text),sc||ARRAY['tycoon.activate'],t);receipt:=pg_temp.checked(q);prior:=fid;
   PERFORM rpg.require(tycoon.condition_at((SELECT revision+1 FROM rpg.installation))->>'label'='healthy' AND tycoon.material_remaining(did,(SELECT revision FROM rpg.installation))=stock.portions-n AND rpg.commit(q)=receipt,'genuine portion cures actual ordinary impairment once');checks:=checks+1;heals:=heals+1;
  END LOOP;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,true,'',t),act,t));checks:=checks+1;
 END IF;
 -- Independent opponent profile, not rescaled by protagonist stats. Qualitative decisive counters precede odds.
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.entity(opponent,'tycoon.actor')),t),ARRAY['entity.create'],t));
 alt1:=jsonb_build_object('result','synthetic achieved limited objective','label','healthy','symptom','','ordinary',false,'opponent_consequence','withdraws','reserved_choice',false);
 alt2:=alt1||jsonb_build_object('result','synthetic objective not attained','opponent_consequence','unharmed');
 FOR n IN 1..3 LOOP
  assessment:=gen_random_uuid();confid:=gen_random_uuid();enc:='synthetic distinct encounter '||n;
  profile:=jsonb_build_object('attribute','STR','encounter_key',enc,'effective_power','100','principal_context_factor','1','counters','synthetic independently established relevant capabilities','circumstance','synthetic actual circumstances','principal_defeats_counters',n=1,'opponent_defeats_counters',n=3,'comparable',n=2,'basis','synthetic independent assessment');
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(assessment,'tycoon.conflict_profile',opponent,profile)),t),ARRAY['record.create'],t));
  v:=jsonb_build_object('principal',p,'opponent',opponent,'encounter_key',enc,'assessment_id',assessment,'attribute','STR','skill_id','','mode',CASE n WHEN 1 THEN 'decisive_success' WHEN 2 THEN 'uncertain' ELSE 'decisive_failure' END,'success',alt1,'failure',CASE WHEN n=3 THEN alt2||jsonb_build_object('label','injured','symptom','synthetic specific injury') ELSE alt2 END,'consent',true,'basis','synthetic bounded nonlethal objective');
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(confid,'tycoon.conflict_fact','tycoon.resolve_conflict',v||jsonb_build_object('success',alt1||'{"opponent_consequence":"killed"}'),t),cc,t));checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(confid,'tycoon.conflict_fact','tycoon.resolve_conflict',v||jsonb_build_object('failure',alt2||'{"label":"critical","symptom":"synthetic mortal danger"}'),t),cc,t));checks:=checks+1;
  SELECT count(*) INTO draws_before FROM rpg.draws;
  IF n=3 THEN
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(confid,'tycoon.conflict_fact','tycoon.resolve_conflict',v,t),cc,t));checks:=checks+1;
   fid:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.economic_fact(confid,'tycoon.conflict_fact','tycoon.resolve_conflict',v,t)||pg_temp.health_effect(fid,p,'conflict',prior,'injured','synthetic specific injury',false,t,t,'','',confid::text),cc||ARRAY['tycoon.condition_record'],t);prior:=fid;
  ELSE q:=pg_temp.time_req(pg_temp.economic_fact(confid,'tycoon.conflict_fact','tycoon.resolve_conflict',v,t),cc,t);END IF;
  actual_power:=tycoon.attribute_at('STR',(SELECT revision+1 FROM rpg.installation),t);receipt:=pg_temp.checked(q);
  SELECT * INTO STRICT cr FROM tycoon.conflict_receipt WHERE id=confid;
  PERFORM rpg.require(rpg.commit(q)=receipt AND (SELECT count(*) FROM rpg.draws)=draws_before+CASE WHEN n=2 THEN 1 ELSE 0 END AND cr.threshold=CASE n WHEN 1 THEN 1000000000 WHEN 2 THEN greatest(1,least(999999999,div(actual_power*1000000000,actual_power+100)))::bigint ELSE 0 END AND (n=2 OR cr.success=(n=1)),'actual decisive or genuine bounded uncertainty and exact retry');checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.conflict_fact','tycoon.resolve_conflict',v,t),cc,t));checks:=checks+1;
 END LOOP;
 PERFORM rpg.require(tycoon.condition_at((SELECT revision+1 FROM rpg.installation))->>'label'='injured','actual conflict injury persisted');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.health_effect(gen_random_uuid(),p,'rest',prior,'injured','synthetic specific injury',false,t,t+1),sc||ARRAY['time.advance'],t+1));checks:=checks+1;
 tr:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(tr,'tycoon.treatment',p,jsonb_build_object('condition_id',prior,'symptom','synthetic specific injury','adequate',true,'basis','synthetic actual specific treatment'))),t),ARRAY['record.create'],t));
 duration:=ceil(2880*100/tycoon.attribute_at('CON',(SELECT revision+1 FROM rpg.installation),t))::bigint;PERFORM rpg.require(tycoon.day_index(anchor,t)=tycoon.day_index(anchor,t+duration),'synthetic injury recovery within current day');
 fid:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.health_effect(fid,p,'rest',prior,'injured','synthetic specific injury',false,t,t+duration,tr::text),sc||ARRAY['time.advance'],t+duration));t:=t+duration;
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_condition(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require(report#>>'{condition,label}'='healthy' AND tycoon.read_monitor(f.id,f.revision,f.context_epoch,f.config_digest)#>>'{condition,label}'='healthy' AND NOT has_table_privilege('candidate_untrusted','tycoon.conflict_receipt','SELECT') AND NOT(report->'condition'?'recovery_n'),'actual treated injury recovery and safe condition read');checks:=checks+1;
 RAISE NOTICE 'candidate condition/conflict checks=% passed; genuine healing portions=%; genuine additional draws=%; decisive outcomes=2; uncertain outcomes=1; report bytes=%',checks,heals,draw_count,octet_length(report::text);
END $$;
