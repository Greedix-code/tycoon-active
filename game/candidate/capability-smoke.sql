-- Synthetic use of actually earned evolution capabilities. No fictional campaign facts or forced rewards.
CREATE FUNCTION pg_temp.capability_effects(fid uuid,outid uuid,p uuid,kind_value text,inputs jsonb,workspace text,out_type text,output jsonb,t bigint,consent boolean DEFAULT true,safe boolean DEFAULT true) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',outid,'type',out_type,'entity_id',p,'schema_version',1,'visibility','private','data',output||jsonb_build_object('source','system.capability:'||fid::text)),t),
 pg_temp.at_effect('event.emit',jsonb_build_object('id',fid,'type','tycoon.capability_fact','visibility','private','data',jsonb_build_object('principal',p,'kind',kind_value,'inputs',inputs,'workspace_id',workspace,'output_id',outid,'consent',consent,'safe',safe,'basis','synthetic verified actual safe evidence-bound result')),t),pg_temp.at_effect('tycoon.use_capability',jsonb_build_object('fact_id',fid),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.progress_origin);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;
 s1 uuid:=gen_random_uuid();s2 uuid:=gen_random_uuid();site1 uuid:=gen_random_uuid();site2 uuid:=gen_random_uuid();
 k1 uuid:=gen_random_uuid();k2 uuid:=gen_random_uuid();w uuid:=gen_random_uuid();research1 uuid:=gen_random_uuid();research2 uuid:=gen_random_uuid();mapping uuid:=gen_random_uuid();fid uuid;
 output jsonb;inputs jsonb;effects jsonb;q jsonb;receipt jsonb;report jsonb;checks integer:=0;inv uuid;v jsonb;result_count bigint;
 sc text[]:=ARRAY['record.create','event.emit','tycoon.use_capability'];
BEGIN
 PERFORM rpg.require(tycoon.capability_stage((SELECT revision+1 FROM rpg.installation))>=4,'actual earned workspace stage required');
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(
 pg_temp.at_effect('entity.create',jsonb_build_object('id',site1,'type','tycoon.world_site','label','synthetic known site A','visibility','private'),t),
 pg_temp.at_effect('entity.create',jsonb_build_object('id',site2,'type','tycoon.world_site','label','synthetic known site B','visibility','private'),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',s1,'type','tycoon.knowledge','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('subject_id',site1,'claim','synthetic acquired site evidence A','source','synthetic actual supplied record','confidence','verified','disclosed_tick',t::text)),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',s2,'type','tycoon.knowledge','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('subject_id',site2,'claim','synthetic acquired site evidence B','source','synthetic actual supplied record','confidence','verified','disclosed_tick',t::text)),t)
 ),ARRAY['entity.create','record.create'],t));
 output:=jsonb_build_object('subject_id',site1,'claim','synthetic bounded analysis','confidence','verified','disclosed_tick',t::text);
 fid:=gen_random_uuid();
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,k1,p,'remote_analysis',jsonb_build_array(gen_random_uuid()),'','tycoon.knowledge',output,t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,k1,p,'remote_analysis',jsonb_build_array(s1),'','tycoon.knowledge',output,t,false),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,k1,p,'remote_analysis',jsonb_build_array(s1),'','tycoon.knowledge',output||jsonb_build_object('subject_id',site2),t),sc,t));checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.capability_effects(fid,k1,p,'remote_analysis',jsonb_build_array(s1),'','tycoon.knowledge',output,t),sc,t);receipt:=pg_temp.checked(q);
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use WHERE id=fid AND output_id=k1 AND kind='remote_analysis' AND stage>=2 AND input_ids=ARRAY[s1]) AND rpg.commit(q)=receipt,'actual remote analysis and exact replay');checks:=checks+1;
 fid:=gen_random_uuid();output:=output||'{"claim":"synthetic useful synthesis of acquired information"}';
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,k2,p,'synthesis',jsonb_build_array(s1,s1),'','tycoon.knowledge',output,t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,k2,p,'synthesis',jsonb_build_array(s1),'','tycoon.knowledge',output,t),sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.capability_effects(fid,k2,p,'synthesis',jsonb_build_array(k1,s2),'','tycoon.knowledge',output,t),sc,t));
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use WHERE output_id=k2 AND kind='synthesis' AND cardinality(input_ids)=2 AND stage>=3),'new actual synthesis consumes distinct acquired evidence including prior capability result');checks:=checks+1;
 fid:=gen_random_uuid();output:=jsonb_build_object('description','synthetic actual private research space','nonliving_only',true,'private_access',true,'reusable',true);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,w,p,'workspace_create','[]','','tycoon.research_workspace',output||'{"nonliving_only":false}',t),sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.capability_effects(fid,w,p,'workspace_create','[]','','tycoon.research_workspace',output,t),sc,t));
 output:=jsonb_build_object('subject_id',site1,'claim','synthetic actual nonliving research result','confidence','verified','disclosed_tick',t::text);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(gen_random_uuid(),research1,p,'workspace_research',jsonb_build_array(k2),gen_random_uuid()::text,'tycoon.knowledge',output,t),sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.capability_effects(gen_random_uuid(),research1,p,'workspace_research',jsonb_build_array(k2),w::text,'tycoon.knowledge',output,t),sc,t));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.capability_effects(gen_random_uuid(),research2,p,'workspace_research',jsonb_build_array(research1),w::text,'tycoon.knowledge',output||'{"claim":"synthetic second actual research result"}',t),sc,t));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.capability_use WHERE workspace_id=w)=2 AND EXISTS(SELECT 1 FROM tycoon.capability_use WHERE kind='workspace_create' AND output_id=w),'actual reusable workspace, distinct subsequent research results');checks:=checks+1;
 -- If earned AP is just below stage 6, exercise a distinct substantive synthetic achievement, not a state patch.
 IF tycoon.capability_stage((SELECT revision+1 FROM rpg.installation))<6 THEN
  inv:=gen_random_uuid();
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('entity.create',jsonb_build_object('id',inv,'type','tycoon.invention','label','synthetic distinct consequential invention','visibility','private'),t)),ARRAY['entity.create'],t));
  v:=jsonb_build_object('principal',p,'family','K','subject_id',inv,'issuer_id','','standing_key','','classification','civilization_principle','basis','synthetic independently established original consequential principle','original',true);
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v,t),ARRAY['event.emit','tycoon.achievement'],t));
 END IF;
 fid:=gen_random_uuid();output:=jsonb_build_object('anchors',jsonb_build_array(site1,site2),'compatibility','synthetic actual compatibility analysis','limitations','synthetic no traversal authorization','travel_authorized',false);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,mapping,p,'anchor_map',jsonb_build_array(s1,s2),'','tycoon.anchor_map',output||'{"travel_authorized":true}',t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.capability_effects(fid,mapping,p,'anchor_map',jsonb_build_array(s1),'','tycoon.anchor_map',output,t),sc,t));checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.capability_effects(fid,mapping,p,'anchor_map',jsonb_build_array(s1,s2),'','tycoon.anchor_map',output,t),sc,t);receipt:=pg_temp.checked(q);
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use WHERE output_id=mapping AND stage>=6 AND kind='anchor_map') AND rpg.commit(q)=receipt,'actual earned anchor mapping with no travel authorization');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',gen_random_uuid(),'type','tycoon.knowledge','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('subject_id',site1,'claim','synthetic raw bypass','source','system.capability:'||gen_random_uuid()::text,'confidence','verified','disclosed_tick',t::text)),t)),ARRAY['record.create'],t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.patch',jsonb_build_object('id',w,'expected_revision',(SELECT revision::text FROM rpg.records WHERE id=w),'set','{"description":"synthetic tamper"}'::jsonb),t)),ARRAY['record.patch'],t));checks:=checks+1;
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_capability_result(f.id,f.revision,f.context_epoch,f.config_digest,ARRAY[k1,k2,w,research1,research2,mapping,gen_random_uuid()]);
 PERFORM rpg.require(jsonb_array_length(report->'results')=6 AND f.tick=t AND position('input_snapshots' in report::text)=0 AND position('system.capability:' in report::text)=0 AND position('travel_authorized' in report::text)>0 AND NOT has_function_privilege('candidate_untrusted','tycoon.use_capability(jsonb,jsonb)','EXECUTE'),'targeted actual results, no private source snapshots or time charge');checks:=checks+1;
 RAISE NOTICE 'candidate capability checks=% passed; evidence analysis, synthesis, reusable research and anchor mapping verified; targeted report bytes=%',checks,octet_length(report::text);
END $$;
