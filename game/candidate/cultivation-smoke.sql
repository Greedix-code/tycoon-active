-- Synthetic cultivation through real operations, not hand-written state rows.
CREATE FUNCTION pg_temp.cult_effects(fid uuid,p uuid,k text,mid uuid,ft bigint,tt bigint,eng bigint,d jsonb,compat text DEFAULT '')
RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',fid,'type','tycoon.cultivation_fact','visibility','private',
 'data',jsonb_build_object('principal',p::text,'kind',k,'method_id',mid::text,'from_tick',ft::text,'to_tick',tt::text,'engaged',eng::text,'details',d,'basis','synthetic actual authorized cultivation fact','compatibility',compat)),tt),
 pg_temp.at_effect('tycoon.cultivate',jsonb_build_object('fact_id',fid),tt))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.progress_origin); t bigint:=(SELECT tick FROM rpg.installation); e bigint; rev bigint;
 method_a uuid:=gen_random_uuid(); method_b uuid:=gen_random_uuid(); prep uuid:=gen_random_uuid(); compat uuid:=gen_random_uuid(); fid uuid; aid uuid;
 terms jsonb; b jsonb; a jsonb; q jsonb; d jsonb; receipt jsonb; gain numeric; count_stage integer; density numeric; base_str numeric; base_com numeric;
 sc text[]:=ARRAY['event.emit','tycoon.cultivate','time.advance']; major_sc text[]:=ARRAY['event.emit','tycoon.cultivate','tycoon.major_breakthrough'];
 checks integer:=0; consumed integer:=0; actual_reward uuid; reward_work numeric; initial_count bigint;
BEGIN
 PERFORM rpg.require(tycoon.cultivation_factor(0,0,'STR')=1 AND tycoon.cultivation_factor(1,10,'STR')=3 AND tycoon.cultivation_factor(1,10,'CHA')=1
 AND tycoon.cultivation_factor(2,10,'CHA')=9 AND tycoon.cultivation_factor(2,10,'STR')=9 AND tycoon.cultivation_factor(3,1,'STR')=36 AND tycoon.cultivation_factor(40,10,'LUCK')=1,'realm factor replacement and equilibrium');checks:=checks+1;
 PERFORM rpg.require(tycoon.foundation_factor(0)=.65 AND tycoon.foundation_factor(4)=5 AND tycoon.foundation_factor(100)>5 AND tycoon.stage_work_n(3)=120000000,'foundation and stage arithmetic');checks:=checks+1;
 terms:=jsonb_build_object('efficiency','1','capacity','1','recovery','1','purification','0.5','passive_fraction','0.25','min_realm','1','max_realm','0','basis','synthetic known and comprehended method');
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(
 pg_temp.at_effect('record.create',jsonb_build_object('id',method_a,'type','tycoon.cultivation_method','entity_id',p,'schema_version',1,'visibility','private','data',terms),t),
 pg_temp.at_effect('tycoon.register_method',jsonb_build_object('method_id',method_a),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',method_b,'type','tycoon.cultivation_method','entity_id',p,'schema_version',1,'visibility','private','data',terms||jsonb_build_object('capacity','2')),t),
 pg_temp.at_effect('tycoon.register_method',jsonb_build_object('method_id',method_b),t)),ARRAY['record.create','tycoon.register_method'],t));
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.patch',jsonb_build_object('id',method_a,'expected_revision',(SELECT revision::text FROM rpg.records WHERE id=method_a),'set',jsonb_build_object('efficiency','1000000')),t)),ARRAY['record.patch'],t));checks:=checks+1;
 rev:=(SELECT revision+1 FROM rpg.installation);base_str:=tycoon.attribute_at('STR',rev,t);base_com:=tycoon.attribute_at('COM',rev,t);
 gain:=(base_com+tycoon.attribute_at('SPI',rev,t))*tycoon.effect_total('modifier','cultivation_efficiency','multiply',rev,t);
 e:=t+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'initiate',method_a,t,e,1,'{"density":"1","consent":false}'),sc,e));checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'initiate',method_a,t,e,1,'{"density":"1","consent":true}'),sc,e);
 receipt:=pg_temp.checked(q);t:=e;rev:=(SELECT revision+1 FROM rpg.installation);
 a:=tycoon.cultivation_projection(rev,t);count_stage:=least(9,div(gain,1200000))::integer;
 PERFORM rpg.require((a->>'realm')::integer=1 AND (a->>'stage')::integer=1+count_stage AND (a->>'work_n')::numeric=gain-count_stage*1200000 AND (a->>'capacity')::numeric=0 AND rpg.commit(q)=receipt,'initial exact work and replay');checks:=checks+1;
 PERFORM rpg.require(tycoon.attribute_at('STR',rev,t)=base_str*tycoon.cultivation_factor(1,1+count_stage,'STR') AND tycoon.attribute_at('COM',rev,t)=base_com AND tycoon.attribute_at('LUCK',rev,t)=tycoon.luck(t),'body physical only and independent Luck');checks:=checks+1;
 d:='{"consent":true,"insight":"1","stability":"1","scope":"1","preparation_id":""}';
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'breakthrough',method_a,t,t,0,d),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'breakthrough',method_a,t,t,0,d||'{"insight":"0"}'),major_sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',method_a,t,t,0,jsonb_build_object('activation_id',gen_random_uuid())),sc,t));checks:=checks+1;
 SELECT x.id,sum(y.value)*12000 INTO actual_reward,reward_work FROM tycoon.reward_activation x JOIN tycoon.reward_effect y ON y.activation_id=x.id
 WHERE y.domain='work' AND y.target='cultivation' AND y.operation='add' GROUP BY x.id ORDER BY x.id LIMIT 1;
 IF actual_reward IS NOT NULL THEN
  b:=tycoon.cultivation_at(rev,t);
  q:=pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',method_a,t,t,0,jsonb_build_object('activation_id',actual_reward)),sc,t);
  PERFORM pg_temp.checked(q);rev:=(SELECT revision+1 FROM rpg.installation);a:=tycoon.cultivation_at(rev,t);
  PERFORM rpg.require((a->>'work_n')::numeric+((a->>'stage')::integer-(b->>'stage')::integer)*1200000=(b->>'work_n')::numeric+reward_work,'real activated resource consumed exactly');
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',method_a,t,t,0,jsonb_build_object('activation_id',actual_reward)),sc,t));
  consumed:=1;checks:=checks+2;
 END IF;
 b:=tycoon.cultivation_at(rev,t);
 gain:=(tycoon.attribute_at('COM',rev,t)+tycoon.attribute_at('SPI',rev,t))*tycoon.effect_total('modifier','cultivation_efficiency','multiply',rev,t);
 density:=greatest(1,ceil(((10-(b->>'stage')::integer)*1200000-(b->>'work_n')::numeric)/gain));
 e:=t+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'practice',method_a,t,e,1,jsonb_build_object('density',density::text,'mode','active')),sc,e));t:=e;rev:=(SELECT revision+1 FROM rpg.installation);
 b:=tycoon.cultivation_at(rev,t);
 PERFORM rpg.require((b->>'stage')::integer=10 AND (b->>'realm')::integer=1,'automatic multi-stage advance stops before major');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'breakthrough',method_a,t,t,0,d),major_sc,t));rev:=(SELECT revision+1 FROM rpg.installation);
 a:=tycoon.cultivation_projection(rev,t);
 PERFORM rpg.require((a->>'realm')::integer=2 AND (a->>'stage')::integer=1 AND (a->>'foundation')::numeric=(b->>'foundation')::numeric+1 AND (a->>'work_n')::numeric=(b->>'work_n')::numeric AND (a->>'quantity')::numeric=0 AND (a->>'capacity')::numeric>0,'safe major, preserved residual, empty new Qi capacity');checks:=checks+1;
 PERFORM rpg.require(tycoon.attribute_at('STR',rev,t)=base_str*tycoon.cultivation_factor(2,1,'STR') AND tycoon.attribute_at('COM',rev,t)=base_com*tycoon.cultivation_factor(2,1,'COM'),'new factor replaces old rather than stacks');checks:=checks+1;
 b:=a;e:=t+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'recover',method_a,t,e,1,'{"density":"480"}'),sc,e));t:=e;rev:=(SELECT revision+1 FROM rpg.installation);a:=tycoon.cultivation_projection(rev,t);
 PERFORM rpg.require((a->>'quantity')::numeric=(a->>'capacity')::numeric AND (a->>'purity')::numeric=(b->>'purity')::numeric,'recovery bounded, purity independent');checks:=checks+1;
 b:=a;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'spend',method_a,t,t,0,jsonb_build_object('quantity',((a->>'capacity')::numeric+1)::text)),sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'spend',method_a,t,t,0,'{"quantity":"1"}'),sc,t));rev:=(SELECT revision+1 FROM rpg.installation);a:=tycoon.cultivation_projection(rev,t);
 PERFORM rpg.require((a->>'quantity')::numeric=(b->>'quantity')::numeric-1 AND (a->>'effective_qi')::numeric=(a->>'quantity')::numeric*(a->>'purity')::numeric,'exact quantity spend and effective Qi');checks:=checks+1;
 b:=a;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'switch',method_b,t,t,0,'{"consent":true}'),sc,t));rev:=(SELECT revision+1 FROM rpg.installation);a:=tycoon.cultivation_projection(rev,t);
 PERFORM rpg.require((a->>'capacity')::numeric=2*(b->>'capacity')::numeric AND a->>'qi_n'=b->>'qi_n' AND a->>'work_n'=b->>'work_n','method switch preserves work and current Qi');checks:=checks+1;
 e:=t+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'recover',method_b,t,e,1,'{"density":"480"}'),sc,e));t:=e;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'switch',method_a,t,t,0,'{"consent":true}'),sc,t));checks:=checks+1;
 rev:=(SELECT revision+1 FROM rpg.installation);b:=tycoon.cultivation_projection(rev,t);
 gain:=(tycoon.attribute_at('COM',rev,t)+tycoon.attribute_at('SPI',rev,t))*tycoon.foundation_factor((b->>'foundation')::numeric)*tycoon.effect_total('modifier','cultivation_efficiency','multiply',rev,t);
 density:=greatest(1,ceil((tycoon.stage_work_n(2)-(b->>'refine_n')::numeric)/gain));
 e:=t+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'refine',method_b,t,e,1,jsonb_build_object('density',density::text)),sc,e));t:=e;rev:=(SELECT revision+1 FROM rpg.installation);a:=tycoon.cultivation_projection(rev,t);
 PERFORM rpg.require((a->>'foundation')::numeric>(b->>'foundation')::numeric AND a->>'stage'=b->>'stage' AND a->>'work_n'=b->>'work_n' AND (a->>'purity')::numeric>(b->>'purity')::numeric,'real foundation refinement and independent purification');checks:=checks+1;
 b:=a;
 q:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',prep,'type','tycoon.preparation_fact','visibility','private','data',jsonb_build_object('principal',p::text,'realm','2','work_equivalent','9000','basis','synthetic actual precommitted preparation')),t))||
 pg_temp.cult_effects(gen_random_uuid(),p,'breakthrough',method_b,t,t,0,d||jsonb_build_object('preparation_id',prep)),major_sc,t);
 PERFORM pg_temp.checked(q);rev:=(SELECT revision+1 FROM rpg.installation);a:=tycoon.cultivation_projection(rev,t);
 PERFORM rpg.require((a->>'realm')::integer=3 AND (a->>'stage')::integer=1 AND a->>'foundation'=b->>'foundation' AND (a->>'work_n')::numeric=0 AND EXISTS(SELECT 1 FROM tycoon.cultivation_step WHERE preparation_id=prep),'safe prepared early breakthrough without conventional foundation gain');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'breakthrough',method_b,t,t,0,d||jsonb_build_object('preparation_id',prep)),major_sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',compat,'type','tycoon.activity_compatibility','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('kinds',jsonb_build_array('training','learning','cultivation'),'basis','synthetic actual parallel routine capability')),t)),ARRAY['record.create'],t));
 e:=t+1;
 d:=jsonb_build_object('principal',p,'kind','training','targets',jsonb_build_array('STR'),'from_tick',t::text,'to_tick',e::text,'engaged','1','talent','1','intensity','1','method_factor','1','compatibility','','provenance','synthetic simultaneous relevant activity');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'practice',method_b,t,e,1,'{"density":"1","mode":"passive"}')||pg_temp.activity_effects(gen_random_uuid(),d,e),sc||ARRAY['tycoon.progress'],e));checks:=checks+1;
 aid:=gen_random_uuid();fid:=gen_random_uuid();
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(fid,p,'practice',method_b,t,e,1,'{"density":"1","mode":"passive"}',compat::text)||pg_temp.activity_effects(aid,d||jsonb_build_object('compatibility',compat),e),sc||ARRAY['tycoon.progress'],e));t:=e;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.cultivation_step WHERE source_id=fid AND compatibility_id=compat) AND EXISTS(SELECT 1 FROM tycoon.activity WHERE source_id=aid AND compatibility_id=compat),'compatible simultaneous actual work');checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.cultivation_step','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.cultivation_projection(bigint,bigint)','EXECUTE'),'private cultivation authority');checks:=checks+1;
 RAISE NOTICE 'candidate cultivation checks=% passed; genuine work-effect activations consumed=%',checks,consumed;
END $$;
