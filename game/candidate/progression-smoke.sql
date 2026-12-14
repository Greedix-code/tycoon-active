-- Synthetic tests, no campaign actor, skill or reward specifics.
CREATE FUNCTION pg_temp.activity_fact(id uuid,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.at_effect('event.emit',jsonb_build_object('id',id,'type','tycoon.activity_fact','visibility','private','data',v),t)
$$;
CREATE FUNCTION pg_temp.activity_effects(id uuid,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.activity_fact(id,v,t),pg_temp.at_effect('tycoon.progress',jsonb_build_object('activity_id',id),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.progress_origin); t bigint:=(SELECT tick FROM rpg.installation); ending bigint; training_source uuid:=gen_random_uuid(); second_id uuid:=gen_random_uuid(); skill_ref uuid:=gen_random_uuid(); duplicate_skill uuid:=gen_random_uuid(); activity jsonb; q jsonb; rec jsonb; checks integer:=0; sc text[]:=ARRAY['time.advance','event.emit','tycoon.progress']; rev bigint; expected numeric;
BEGIN
 PERFORM rpg.require(tycoon.attribute_at('STR',(SELECT revision+1 FROM rpg.installation),t)=100 AND (SELECT count(*) FROM tycoon.progress_entry)=0,'synthetic attributes not initialized');
 q:=pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(skill_ref,'tycoon.skill',p,jsonb_build_object('canonical_key','fixture.discipline','discipline','synthetic discipline','scope','synthetic scope','basis','independent learning fact')),pg_temp.e('tycoon.register_skill',jsonb_build_object('skill_id',skill_ref))),t),ARRAY['record.create','tycoon.register_skill'],t);
 PERFORM pg_temp.checked(q);
 q:=pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(duplicate_skill,'tycoon.skill',p,jsonb_build_object('canonical_key','fixture.discipline','discipline','duplicate','scope','duplicate','basis','synthetic')),pg_temp.e('tycoon.register_skill',jsonb_build_object('skill_id',duplicate_skill))),t),ARRAY['record.create','tycoon.register_skill'],t);
 PERFORM pg_temp.reject(q);checks:=checks+1;
 ending:=t+60;
 activity:=jsonb_build_object('principal',p,'kind','training','targets',jsonb_build_array('STR','CON'),'from_tick',t::text,'to_tick',ending::text,'engaged','60','talent','1','intensity','5','method_factor','1','compatibility','','provenance','synthetic relevant engaged activity');
 q:=pg_temp.time_req(pg_temp.activity_effects(training_source,activity,ending),sc,ending);
 rec:=pg_temp.checked(q);
 PERFORM rpg.require((SELECT count(*) FROM tycoon.progress_entry WHERE source_id=training_source)=2 AND rpg.commit(q)=rec,'training receipt replay');checks:=checks+1;
 t:=ending;ending:=t+60;
 activity:=activity||jsonb_build_object('from_tick',t::text,'to_tick',ending::text);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.activity_effects(second_id,activity,ending),sc,ending));
 rev:=(SELECT revision+1 FROM rpg.installation);
 PERFORM rpg.require(tycoon.attribute_at('STR',rev,ending)=101 AND tycoon.attribute_at('CON',rev,ending)=101 AND tycoon.attribute_at('AGI',rev,ending)=100,'cumulative split training exact');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activity_effects(gen_random_uuid(),activity,ending),ARRAY['event.emit','tycoon.progress'],ending));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activity_effects(gen_random_uuid(),activity||jsonb_build_object('targets',jsonb_build_array('LUCK')),ending),ARRAY['event.emit','tycoon.progress'],ending));checks:=checks+1;
 t:=ending;ending:=t+60;
 activity:=jsonb_build_object('principal',p,'kind','learning','targets',jsonb_build_array(skill_ref),'from_tick',t::text,'to_tick',ending::text,'engaged','60','talent','20','source_quality','100','experience','5','compatibility','','provenance','synthetic extraordinary learning capability and source');
 q:=pg_temp.time_req(pg_temp.activity_effects(gen_random_uuid(),activity,ending),sc,ending);
 rec:=pg_temp.checked(q);
 PERFORM rpg.require((SELECT count(*) FROM tycoon.mastery_achievement WHERE skill_id=skill_ref)=3 AND (SELECT sum(ap) FROM tycoon.mastery_achievement)=13 AND (SELECT count(*) FROM tycoon.evolution_grant)=1 AND (SELECT stage FROM tycoon.evolution_grant)=2 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind IN ('mastery_achievement','evolution'))=8 AND rpg.commit(q)=rec,'automatic first mastery thresholds and stage package');checks:=checks+1;
 t:=ending;ending:=t+60;
 activity:=activity||jsonb_build_object('from_tick',t::text,'to_tick',ending::text,'talent','200');
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.activity_effects(gen_random_uuid(),activity,ending),sc,ending));
 PERFORM rpg.require((SELECT sum(ap) FROM tycoon.mastery_achievement)=40 AND (SELECT count(*) FROM tycoon.mastery_achievement)=4 AND (SELECT max(stage) FROM tycoon.evolution_grant)=3 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind IN ('mastery_achievement','evolution'))=12,'second threshold cascade');checks:=checks+1;
 t:=ending;ending:=t+10;
 PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],ending));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.activity)=4 AND (SELECT count(*) FROM tycoon.mastery_achievement)=4 AND tycoon.attribute_at('STR',(SELECT revision+1 FROM rpg.installation),ending)=101,'no advancement from elapsed time alone');checks:=checks+1;
 PERFORM rpg.require(tycoon.isqrt(0)=0 AND tycoon.isqrt(999999999999999999999999)=999999999999 AND tycoon.isqrt(1000000000000000000000000)=1000000000000 AND tycoon.rank_at(999999999999)=0 AND tycoon.rank_at(1000000000000)=1 AND tycoon.rank_at(100000000000000000000)=9 AND (tycoon.evolution_terms(20)->>'threshold')::numeric>324,'integer boundaries and continuing evolution');checks:=checks+1;
 RAISE NOTICE 'candidate progression checks=% passed; no private details emitted',checks;
END $$;
