-- Synthetic independent-world and delegated task execution through the real pinned scheduler.
CREATE FUNCTION pg_temp.world_req(effects jsonb,scopes text[],mandates text[],target bigint,stop_due boolean DEFAULT false) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_set(pg_temp.time_req(effects,scopes,target),'{authorization,mandates}',to_jsonb(mandates))||jsonb_build_object('stop_at_due',stop_due)
$$;
CREATE FUNCTION pg_temp.world_schedule(fid uuid,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.mission_fact(fid,'tycoon.world_plan_fact',v,t),
 pg_temp.at_effect('task.create',jsonb_build_object('id',v->>'task_id','type',CASE WHEN v->>'kind'='delegated' THEN 'tycoon.objective_milestone' ELSE 'tycoon.world_milestone' END,'owner_id',v->>'actor_id','due_tick',v->>'due_tick','mandate',CASE WHEN v->>'kind'='delegated' THEN v->>'mandate_id' ELSE 'world:'||(v->>'thread_id') END,'mode',CASE WHEN v->>'visibility'='immediate' THEN 'gm' ELSE 'module' END,'module_action',CASE WHEN v->>'visibility'='immediate' THEN NULL ELSE 'tycoon.world_execute' END,'arguments',CASE WHEN v->>'visibility'='immediate' THEN '{}'::jsonb ELSE jsonb_build_object('plan_id',fid) END,'visibility','private','data',jsonb_build_object('source_id',fid)),t),
 pg_temp.at_effect('tycoon.world_register',jsonb_build_object('fact_id',fid),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.origin);t bigint:=(SELECT tick FROM rpg.installation);start_t bigint:=t;
 npc uuid:=gen_random_uuid();manager uuid:=gen_random_uuid();delegate uuid:=gen_random_uuid();root uuid:=gen_random_uuid();leaf uuid:=gen_random_uuid();
 thread_a uuid:=gen_random_uuid();thread_b uuid:=gen_random_uuid();objective_ref uuid:=gen_random_uuid();
 plan_a uuid:=gen_random_uuid();plan_b uuid:=gen_random_uuid();plan_c uuid:=gen_random_uuid();plan_d uuid:=gen_random_uuid();
 task_a uuid:=gen_random_uuid();task_b uuid:=gen_random_uuid();task_c uuid:=gen_random_uuid();task_d uuid:=gen_random_uuid();
 v jsonb;a jsonb;b jsonb;c jsonb;d jsonb;q jsonb;receipt jsonb;out_value jsonb;res jsonb;f rpg.installation%ROWTYPE;fid uuid;checks integer:=0;
 schedule_sc text[]:=ARRAY['event.emit','task.create','tycoon.world_register'];run_sc text[]:=ARRAY['time.advance','task.run','tycoon.world_execute'];
 resolve_sc text[]:=ARRAY['event.emit','tycoon.world_resolve','task.resolve','tycoon.reserved_decision'];tokens text[]:=ARRAY['world:'||thread_a,'world:'||thread_b,leaf::text];
BEGIN
 -- Independent actor, two distinct private threads, delegated objective and actual nested mandate.
 v:=jsonb_build_object('static_ref','synthetic only','aim','independent fixture objective','next_step','next actual fixture milestone','due_tick',(t+2)::text,'visibility','private');
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(
 pg_temp.at_effect('entity.create',jsonb_build_object('id',npc,'type','tycoon.actor','label','synthetic independent NPC','visibility','private'),t),
 pg_temp.at_effect('entity.create',jsonb_build_object('id',manager,'type','tycoon.actor','label','synthetic delegate root','visibility','private'),t),
 pg_temp.at_effect('entity.create',jsonb_build_object('id',delegate,'type','tycoon.actor','label','synthetic subordinate','visibility','private'),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',thread_a,'type','tycoon.thread','schema_version',1,'visibility','private','data',v),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',thread_b,'type','tycoon.thread','schema_version',1,'visibility','private','data',v),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',root,'type','tycoon.mandate','entity_id',manager,'schema_version',1,'visibility','private','data',jsonb_build_object('principal',p,'scope',jsonb_build_object('actions',jsonb_build_array('tycoon.world_execute','tycoon.payment'),'accounts','[]'::jsonb,'delegator',p),'reserved','[]'::jsonb,'parent','','effective_tick',t::text,'revoked_tick','')),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',leaf,'type','tycoon.mandate','entity_id',delegate,'schema_version',1,'visibility','private','data',jsonb_build_object('principal',p,'scope',jsonb_build_object('actions',jsonb_build_array('tycoon.world_execute'),'accounts','[]'::jsonb,'delegator',manager),'reserved','[]'::jsonb,'parent',root,'effective_tick',t::text,'revoked_tick','')),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',objective_ref,'type','tycoon.objective','entity_id',delegate,'schema_version',1,'visibility','private','data',jsonb_build_object('objective','synthetic nonfinancial objective','status','assigned','mandate_id',leaf,'next_step','actual competent objective completion','due_tick',(t+1)::text)),t)
 ),ARRAY['entity.create','record.create'],t));
 a:=jsonb_build_object('task_id',task_a,'thread_id',thread_a,'actor_id',npc,'prior_plan','','kind','independent','layer','individual','trigger','scheduled','visibility','background','mandate_id','','due_tick',(t+2)::text,'objective','independent fixture aim','outcome','actual offscreen milestone','next_step','independent next meaningful milestone','basis','precommitted independent actor means and circumstances');
 b:=a||jsonb_build_object('task_id',task_b,'thread_id',thread_b,'due_tick',(t+4)::text,'visibility','immediate','outcome','','objective','synthetic actual reserved decision');
 c:=a||jsonb_build_object('task_id',task_c,'thread_id',objective_ref,'actor_id',delegate,'kind','delegated','layer','organization','due_tick',(t+1)::text,'mandate_id',leaf,'outcome','synthetic routine objective achieved','next_step','next actual delegated milestone');
 PERFORM pg_temp.reject(pg_temp.world_req(jsonb_build_array(pg_temp.world_schedule(plan_a,a,t)->1),ARRAY['task.create'],tokens,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.world_req(pg_temp.world_schedule(plan_a,a||jsonb_build_object('actor_id',p),t),schedule_sc,tokens,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.world_req(pg_temp.world_schedule(plan_b,b||jsonb_build_object('outcome','invented protagonist choice'),t),schedule_sc,tokens,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.world_req(pg_temp.world_schedule(plan_a,a,t)||pg_temp.world_schedule(plan_b,b,t)||pg_temp.world_schedule(plan_c,c,t),schedule_sc,tokens,t));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.world_plan)=3 AND (SELECT count(*) FROM tycoon.world_outcome)=0,'registered actual plans not premature outcomes');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.world_req(jsonb_build_array(pg_temp.at_effect('tycoon.world_execute',jsonb_build_object('plan_id',plan_a),t)),ARRAY['tycoon.world_execute'],tokens,t));checks:=checks+1;
 SELECT * INTO STRICT f FROM rpg.installation;
 out_value:=tycoon.world_advance(f.id,f.revision,f.context_epoch,f.config_digest,t+5,run_sc,tokens);
 PERFORM rpg.require(out_value->>'earliest_review_tick'=(t+4)::text AND out_value#>>'{boundary,id}'=task_b::text,'meaningful reserved interruption planner');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.world_req('[]',run_sc,tokens,t+5));checks:=checks+1;
 q:=pg_temp.world_req('[]',run_sc,tokens,t+4,true);receipt:=pg_temp.checked(q);t:=t+4;
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t AND (SELECT count(*) FROM tycoon.world_outcome WHERE kind='autonomous')=2 AND EXISTS(SELECT 1 FROM tycoon.world_outcome WHERE plan_id=plan_a AND tick=start_t+2) AND EXISTS(SELECT 1 FROM tycoon.world_outcome WHERE plan_id=plan_c AND tick=start_t+1 AND jsonb_array_length(authority->'chain')=2) AND (SELECT status FROM rpg.tasks WHERE id=task_b)='scheduled' AND rpg.commit(q)=receipt,'independent and delegated milestones settled during authorized skip, boundary preserved');checks:=checks+1;
 res:=jsonb_build_object('status','resolved','plan_id',plan_b,'outcome','actual fixture decision outcome','next_step','actual chosen next step');
 v:=jsonb_build_object('plan_id',plan_b,'kind','decision','decision','synthetic player authorized choice','outcome',res->>'outcome','next_step',res->>'next_step','basis','actual synthetic player choice authority');
 d:=jsonb_build_object('id',task_b,'expected_revision',(SELECT revision::text FROM rpg.tasks WHERE id=task_b),'resolution',res);
 PERFORM pg_temp.reject(pg_temp.world_req(jsonb_build_array(pg_temp.at_effect('task.resolve',d,t)),ARRAY['task.resolve'],tokens,t));checks:=checks+1;
 q:=pg_temp.world_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.world_resolution_fact','tycoon.world_resolve',v,t)||jsonb_build_array(pg_temp.at_effect('task.resolve',d,t)),ARRAY['event.emit','tycoon.world_resolve','task.resolve'],tokens,t);
 PERFORM pg_temp.reject(q);checks:=checks+1;
 q:=jsonb_set(q,'{authorization,scopes}',to_jsonb(resolve_sc));PERFORM pg_temp.checked(q);
 PERFORM rpg.require((SELECT result FROM tycoon.world_outcome WHERE plan_id=plan_b)=res AND (SELECT status FROM rpg.tasks WHERE id=task_b)='resolved','authorized reserved choice resolved');checks:=checks+1;
 d:=c||jsonb_build_object('task_id',task_d,'prior_plan',plan_c,'due_tick',(t+2)::text,'outcome','synthetic further delegated outcome');
 PERFORM pg_temp.checked(pg_temp.world_req(pg_temp.world_schedule(plan_d,d,t),schedule_sc,tokens,t));
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.patch',jsonb_build_object('id',root,'expected_revision',(SELECT revision::text FROM rpg.records WHERE id=root),'set',jsonb_build_object('revoked_tick',t::text)),t)),ARRAY['record.patch'],t));
 SELECT * INTO STRICT f FROM rpg.installation;
 out_value:=tycoon.world_advance(f.id,f.revision,f.context_epoch,f.config_digest,t+3,run_sc,tokens);
 PERFORM rpg.require(out_value->>'earliest_review_tick'=(t+2)::text AND out_value#>>'{boundary,id}'=task_d::text AND NOT(out_value->'eligible_mandates'?leaf::text),'ancestor revocation becomes meaningful stop');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.world_req('[]',run_sc,tokens,t+2,true));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.world_req('[]',run_sc,array_remove(tokens,leaf::text),t+2,true));t:=t+2;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.world_outcome WHERE plan_id=plan_d) AND (SELECT status FROM rpg.tasks WHERE id=task_d)='scheduled','revoked work not falsely completed');checks:=checks+1;
 v:=jsonb_build_object('plan_id',plan_d,'kind','canceled','decision','','outcome','','next_step','','basis','actual revoked fixture mandate');
 res:=jsonb_build_object('status','canceled','plan_id',plan_d);
 d:=jsonb_build_object('id',task_d,'expected_revision',(SELECT revision::text FROM rpg.tasks WHERE id=task_d),'resolution',res);
 PERFORM pg_temp.checked(pg_temp.world_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.world_resolution_fact','tycoon.world_resolve',v,t)||jsonb_build_array(pg_temp.at_effect('task.cancel',d,t)),ARRAY['event.emit','tycoon.world_resolve','tycoon.world_cancel','task.cancel'],tokens,t));
 PERFORM rpg.require((SELECT status FROM rpg.tasks WHERE id=task_d)='canceled' AND (SELECT kind FROM tycoon.world_outcome WHERE plan_id=plan_d)='canceled' AND (SELECT result FROM tycoon.world_outcome WHERE plan_id=plan_c)->>'status'='resolved','prospective cancellation preserves prior legitimate completion');checks:=checks+1;
 fid:=gen_random_uuid();v:=jsonb_build_object('opportunity_key','synthetic distinct substantive encounter','basis','actual independent synthetic first opportunity');
 q:=pg_temp.time_req(pg_temp.mission_effect(fid,'tycoon.world_fortune_fact','tycoon.world_fortune_check',v,t),ARRAY['event.emit','tycoon.world_fortune_check'],t);receipt:=pg_temp.checked(q);
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.world_fortune w JOIN rpg.draws r ON r.id=w.draw_id WHERE w.source_id=fid AND w.favorable=(r.result<tycoon.binary(15,100,w.luck))) AND rpg.commit(q)=receipt,'genuine independent favorable check and exact retry');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.world_fortune_fact','tycoon.world_fortune_check',v,t),ARRAY['event.emit','tycoon.world_fortune_check'],t));checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.world_plan','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.world_advance(uuid,bigint,bigint,text,bigint,text[],text[])','EXECUTE'),'private world planning authority');checks:=checks+1;
 RAISE NOTICE 'candidate world checks=% passed; independent/delegated milestones, decision and revocation boundaries verified',checks;
END $$;
