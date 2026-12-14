-- Isolated synthetic mission exercise; no actual campaign narrative or private outcome output.
CREATE FUNCTION pg_temp.mission_fact(id uuid,typ text,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT pg_temp.at_effect('event.emit',jsonb_build_object('id',id,'type',typ,'visibility','private','data',v),t)
$$;
CREATE FUNCTION pg_temp.mission_effect(id uuid,typ text,action text,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.mission_fact(id,typ,v,t),pg_temp.at_effect(action,jsonb_build_object('fact_id',id),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.origin); t bigint:=(SELECT tick FROM rpg.installation); rev bigint;
 source_a uuid;source_b uuid;source_c uuid;fid uuid;result_ref uuid;res_id uuid;v jsonb;a jsonb;b jsonb;c jsonb;d jsonb;q jsonb;receipt jsonb;
 m tycoon.mission_offer%ROWTYPE; chk tycoon.mission_check%ROWTYPE; event_n integer:=0; check_n integer:=0; i integer; before_credits bigint; actual_count bigint;
 trig_sc text[]:=ARRAY['event.emit','tycoon.mission_trigger']; offer_sc text[]:=ARRAY['event.emit','tycoon.mission_materialize']; settle_sc text[]:=ARRAY['event.emit','tycoon.mission_settle'];
BEGIN
 PERFORM rpg.require(tycoon.mission_probability('{"trigger_key":"fixture","qualifiers":["opportunity","accomplishment","discovery"],"basis":"fixture"}')=60 AND tycoon.mission_probability('{"trigger_key":"fixture","qualifiers":["opportunity","accomplishment"],"basis":"fixture"}')=50 AND tycoon.mission_probability('{"trigger_key":"fixture","qualifiers":["opportunity"],"basis":"fixture"}')=40,'specific mission probability precedence');check_n:=check_n+1;
 PERFORM rpg.require(tycoon.mission_reward('M02','historic')='["supreme","premium","premium","premium"]' AND tycoon.mission_reward('M05','moderate')='["standard","standard","standard"]','fixed approved mission reward terms');check_n:=check_n+1;
 -- Distinct actual synthetic trigger identities. Every genuine result retained, no repeat for failed roll.
 FOR i IN 1..8 LOOP
  fid:=gen_random_uuid();v:=jsonb_build_object('trigger_key','synthetic occurrence '||i,'qualifiers',jsonb_build_array('opportunity','discovery'),'basis','independent synthetic event evidence');
  q:=pg_temp.time_req(pg_temp.mission_effect(fid,'tycoon.mission_trigger_fact','tycoon.mission_trigger',v,t),trig_sc,t);
  receipt:=pg_temp.checked(q);
  SELECT * INTO STRICT chk FROM tycoon.mission_check WHERE source_id=fid;
  PERFORM rpg.require(chk.probability=60 AND chk.issued=((SELECT result FROM rpg.draws WHERE id=chk.draw_id)<600000000) AND rpg.commit(q)=receipt,'event receipt and replay');
  event_n:=event_n+CASE WHEN chk.issued THEN 1 ELSE 0 END;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_trigger_fact','tycoon.mission_trigger',v,t),trig_sc,t));
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.mission_check)=8 AND (SELECT count(*) FROM tycoon.mission_check WHERE issued)=event_n,'persistent successful and unsuccessful checks');check_n:=check_n+2;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('rng.draw',jsonb_build_object('id',gen_random_uuid(),'stream','tycoon.mission_choice','purpose','unauthorized fixture draw','upper_bound','2'),t)),ARRAY['rng.draw'],t));check_n:=check_n+1;
 SELECT id INTO STRICT source_a FROM tycoon.offers WHERE kind='mission' ORDER BY id LIMIT 1;
 SELECT id INTO STRICT source_b FROM tycoon.offers WHERE kind='mission' AND id<>source_a ORDER BY id LIMIT 1;
 a:=jsonb_build_object('objective_key','fixture.objective.a','template','M01','significance','minor','objective','synthetic useful commercial agreement','criterion','actual executed independent agreement','deadline','','basis','actual independent fixture opportunity');
 b:=jsonb_build_object('objective_key','fixture.objective.b','template','M03','significance','moderate','objective','synthetic useful creation','criterion','actual completed useful creation','deadline','','basis','actual fixture means and discipline');
 c:=jsonb_build_object('objective_key','fixture.objective.c','template','M05','significance','moderate','objective','synthetic distinct useful competency','criterion','actual demonstrated competency','deadline','','basis','actual fixture available discipline');
 v:=jsonb_build_object('offer_id',source_a,'candidates',jsonb_build_array(b,c,a),'basis','precommitted actual fixture choice set');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v||jsonb_build_object('offer_id',gen_random_uuid()),t),offer_sc,t));check_n:=check_n+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v||jsonb_build_object('candidates',jsonb_build_array(a,a)),t),offer_sc,t));check_n:=check_n+1;
 q:=pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v,t),offer_sc,t);receipt:=pg_temp.checked(q);
 SELECT * INTO STRICT m FROM tycoon.mission_offer WHERE offer_id=source_a;
 PERFORM rpg.require(m.candidates=jsonb_build_array(a,b) AND m.chosen=m.candidates->(SELECT result::integer FROM rpg.draws WHERE id=m.draw_id) AND m.source_kind='daily' AND rpg.commit(q)=receipt,'frozen contextual selection and exact retry');check_n:=check_n+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v,t),offer_sc,t));check_n:=check_n+1;
 -- Exhausted objective cannot be recycled; the pending success remains intact.
 v:=jsonb_build_object('offer_id',source_b,'candidates',jsonb_build_array(m.chosen),'basis','duplicate synthetic objective');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v,t),offer_sc,t));check_n:=check_n+1;
 v:=v||jsonb_build_object('candidates',jsonb_build_array(m.chosen,c));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v,t),offer_sc,t));
 PERFORM rpg.require((SELECT chosen FROM tycoon.mission_offer WHERE offer_id=source_b)=c AND (SELECT reward FROM tycoon.mission_offer WHERE offer_id=source_b)='["standard","standard","standard"]','noncoercive distinct fallback retained');check_n:=check_n+1;
 before_credits:=(SELECT count(*) FROM tycoon.entitlement);
 v:=jsonb_build_object('offer_id',source_b,'outcome','decline','result_id','','basis','synthetic voluntary refusal');
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_resolution_fact','tycoon.mission_settle',v,t),settle_sc,t));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.entitlement)=before_credits AND EXISTS(SELECT 1 FROM tycoon.mission_resolution WHERE offer_id=source_b AND outcome='decline' AND result_id IS NULL),'refusal no credit or penalty');check_n:=check_n+1;
 result_ref:=gen_random_uuid();res_id:=gen_random_uuid();
 v:=jsonb_build_object('offer_id',source_a,'outcome','complete','result_id',result_ref,'basis','synthetic verified actual completion');
 d:=jsonb_build_object('principal',p,'objective_key',m.objective_key,'criterion',m.chosen->>'criterion','actual_outcome','synthetic actual completed matching objective','basis','trusted independent fixture outcome');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_resolution_fact','tycoon.mission_settle',v,t),settle_sc,t));check_n:=check_n+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.mission_fact(result_ref,'tycoon.mission_result_fact',d||jsonb_build_object('criterion','different criterion'),t))||pg_temp.mission_effect(res_id,'tycoon.mission_resolution_fact','tycoon.mission_settle',v,t),settle_sc,t));check_n:=check_n+1;
 q:=pg_temp.time_req(jsonb_build_array(pg_temp.mission_fact(result_ref,'tycoon.mission_result_fact',d,t))||pg_temp.mission_effect(res_id,'tycoon.mission_resolution_fact','tycoon.mission_settle',v,t),settle_sc,t);
 receipt:=pg_temp.checked(q);
 SELECT count(*) INTO actual_count FROM tycoon.entitlement WHERE source_kind='mission' AND source_id=source_a;
 PERFORM rpg.require(actual_count=jsonb_array_length(m.reward) AND (SELECT count(*) FROM tycoon.entitlement)=before_credits+actual_count AND rpg.commit(q)=receipt,'actual matching completion and reward settlement exactly once');check_n:=check_n+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_resolution_fact','tycoon.mission_settle',v,t),settle_sc,t));check_n:=check_n+1;
 SELECT offer_id INTO source_c FROM tycoon.mission_check WHERE issued ORDER BY source_id LIMIT 1;
 IF source_c IS NOT NULL THEN
  v:=jsonb_build_object('offer_id',source_c,'candidates',jsonb_build_array(c||jsonb_build_object('objective_key','fixture.objective.event','objective','distinct actual fixture creation','criterion','actual distinct creation')),'basis','actual distinct event fallback');
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.mission_candidates_fact','tycoon.mission_materialize',v,t),offer_sc,t));
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.mission_offer WHERE offer_id=source_c AND source_kind='event'),'successful event mission materialized');check_n:=check_n+1;
 END IF;
 rev:=(SELECT revision+1 FROM rpg.installation);
 IF event_n>0 THEN
  PERFORM rpg.require(tycoon.mission_gap((SELECT max(day_index) FROM tycoon.day_receipt),t+1,rev)=1,'event issuance resets daily gap');check_n:=check_n+1;
 END IF;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.mission_offer','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.mission_materialize(jsonb,jsonb)','EXECUTE'),'private mission authority');check_n:=check_n+1;
 RAISE NOTICE 'candidate mission checks=% passed; distinct genuine event checks=8; event successes=%',check_n,event_n;
END $$;
