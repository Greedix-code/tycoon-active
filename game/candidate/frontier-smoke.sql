-- Exercise actual earned stages using distinct synthetic achievement receipts, never raw AP patches.
CREATE FUNCTION pg_temp.frontier_effects(fid uuid,outid uuid,p uuid,kind_value text,anchors jsonb,laws jsonb,inputs jsonb,mapid uuid,w text,movement text,t bigint,authorized boolean DEFAULT true,reversible boolean DEFAULT true) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',outid,'type','tycoon.frontier_result','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('source','system.frontier:'||fid::text,'kind',kind_value,'anchors',anchors,'laws',laws,'nonliving_only',true,'verified',true,'reversible',reversible,'travel_authorized',false,'result','synthetic substantive verified result for '||kind_value,'limitations','synthetic bounded nonliving operation only')),t),pg_temp.at_effect('event.emit',jsonb_build_object('id',fid,'type','tycoon.frontier_fact','visibility','private','data',jsonb_build_object('principal',p,'kind',kind_value,'anchors',anchors,'laws',laws,'inputs',inputs,'map_id',mapid,'workspace_id',w,'movement_id',movement,'output_id',outid,'consent',true,'safe',true,'authorized',authorized,'basis','synthetic actual authority and grounded result')),t),pg_temp.at_effect('tycoon.use_frontier',jsonb_build_object('fact_id',fid),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;
 mapid uuid;w uuid;anchor1 uuid;anchor2 uuid;known1 uuid;known2 uuid;law1 uuid:=gen_random_uuid();law2 uuid:=gen_random_uuid();k1 uuid:=gen_random_uuid();k2 uuid:=gen_random_uuid();
 insp uuid:=gen_random_uuid();design uuid:=gen_random_uuid();domain uuid:=gen_random_uuid();projection uuid:=gen_random_uuid();route uuid:=gen_random_uuid();composed uuid:=gen_random_uuid();
 asset_ref uuid;profile_ref uuid:=gen_random_uuid();store_ref uuid:=gen_random_uuid();move_ref uuid:=gen_random_uuid();fid uuid;inv uuid;v jsonb;effects jsonb;q jsonb;receipt jsonb;outrow jsonb;report jsonb;
 current_item tycoon.inventory_step%ROWTYPE;target integer;earned integer:=0;checks integer:=0;current_stage integer;sc text[]:=ARRAY['record.create','event.emit','tycoon.use_frontier'];
BEGIN
 SELECT output_id INTO STRICT mapid FROM tycoon.capability_use WHERE kind='anchor_map' LIMIT 1;
 SELECT output_id INTO STRICT w FROM tycoon.capability_use WHERE kind='workspace_create' LIMIT 1;
 SELECT (data->'anchors'->>0)::uuid,(data->'anchors'->>1)::uuid INTO STRICT anchor1,anchor2 FROM rpg.records WHERE id=mapid;
 SELECT id INTO STRICT known1 FROM rpg.records WHERE type='tycoon.knowledge' AND entity_id=p AND data->>'subject_id'=anchor1::text ORDER BY revision LIMIT 1;
 SELECT id INTO STRICT known2 FROM rpg.records WHERE type='tycoon.knowledge' AND entity_id=p AND data->>'subject_id'=anchor2::text ORDER BY revision LIMIT 1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.entity(law1,'tycoon.law_family'),pg_temp.entity(law2,'tycoon.law_family'),pg_temp.record(k1,'tycoon.knowledge',p,jsonb_build_object('subject_id',law1,'claim','synthetic established independent law A','source','synthetic acquired evidence','confidence','verified','disclosed_tick',t::text)),pg_temp.record(k2,'tycoon.knowledge',p,jsonb_build_object('subject_id',law2,'claim','synthetic established independent law B','source','synthetic acquired evidence','confidence','verified','disclosed_tick',t::text))),t),ARRAY['entity.create','record.create'],t));
 -- pg_temp record helpers default to zero tick; retime above operation explicitly in generated requests.
 PERFORM rpg.require(tycoon.frontier_limit('inspect',7)=1 AND tycoon.frontier_limit('inspect',12)=2 AND tycoon.frontier_limit('route',16)=2,'prospective compositional stage cycle');checks:=checks+1;
 BEGIN PERFORM tycoon.frontier_limit('route',10);RAISE EXCEPTION 'locked stage accepted' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;checks:=checks+1;
 FOR target IN 7..12 LOOP
  WHILE tycoon.capability_stage((SELECT revision+1 FROM rpg.installation))<target LOOP
   PERFORM rpg.require(earned<100,'bounded synthetic frontier achievement fixture');
   inv:=gen_random_uuid();
   effects:=jsonb_build_array(pg_temp.at_effect('entity.create',jsonb_build_object('id',inv,'type','tycoon.invention','label','synthetic distinct foundational law invention '||earned,'visibility','private'),t));
   v:=jsonb_build_object('principal',p,'family','K','subject_id',inv,'issuer_id','','standing_key','','classification','foundational_law','basis','synthetic distinct independently established foundational result '||earned,'original',true);
   PERFORM pg_temp.checked(pg_temp.time_req(effects||pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v,t),ARRAY['entity.create','event.emit','tycoon.achievement'],t));
   earned:=earned+1;
  END LOOP;
  current_stage:=tycoon.capability_stage((SELECT revision+1 FROM rpg.installation));fid:=gen_random_uuid();
  IF target=7 THEN
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.frontier_effects(fid,insp,p,'inspect',jsonb_build_array(anchor1), '[]',jsonb_build_array(known1),mapid,'','',t,false),sc,t));checks:=checks+1;
   q:=pg_temp.time_req(pg_temp.frontier_effects(fid,insp,p,'inspect',jsonb_build_array(anchor1),'[]',jsonb_build_array(known1),mapid,'','',t),sc,t);receipt:=pg_temp.checked(q);
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=insp AND kind='inspect' AND stage>=7) AND rpg.commit(q)=receipt,'actual inspection and exact replay');checks:=checks+1;
   IF current_stage<12 THEN
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.frontier_effects(gen_random_uuid(),gen_random_uuid(),p,'inspect',jsonb_build_array(anchor1,anchor2),'[]',jsonb_build_array(known1,known2),mapid,'','',t),sc,t));checks:=checks+1;
   END IF;
  ELSIF target=8 THEN
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.frontier_effects(fid,design,p,'design',jsonb_build_array(anchor1),jsonb_build_array(law1),jsonb_build_array(insp,known1),mapid,w::text,'',t),sc,t));checks:=checks+1;
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.frontier_effects(fid,design,p,'design',jsonb_build_array(anchor1),jsonb_build_array(law1),jsonb_build_array(insp,k1),mapid,w::text,'',t),sc,t));
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=design AND kind='design' AND stage>=8),'actual design from prior inspection and understood law');checks:=checks+1;
  ELSIF target=9 THEN
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.frontier_effects(fid,domain,p,'domain',jsonb_build_array(anchor1),jsonb_build_array(law1),jsonb_build_array(insp,k1),mapid,w::text,'',t),sc,t));checks:=checks+1;
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.frontier_effects(fid,domain,p,'domain',jsonb_build_array(anchor1),jsonb_build_array(law1),jsonb_build_array(design,k1),mapid,w::text,'',t),sc,t));
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=domain AND kind='domain' AND stage>=9),'actual isolated nonliving domain from verified design');checks:=checks+1;
  ELSIF target=10 THEN
   SELECT * INTO STRICT current_item FROM tycoon.inventory_step WHERE kind='project' ORDER BY revision DESC LIMIT 1;
   asset_ref:=current_item.asset_id;
   v:=current_item.evidence||jsonb_build_object('kind','store','prior_id',current_item.id,'profile_id',profile_ref,'destination','','knowledge_id','','within_reach',true);
   effects:=jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',profile_ref,'type','tycoon.portable_item','entity_id',asset_ref,'schema_version',1,'visibility','private','data',current_item.frozen_condition->'data'),t))||pg_temp.economic_fact(store_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t);
   PERFORM pg_temp.checked(pg_temp.time_req(effects,ARRAY['record.create','event.emit','tycoon.inventory_move'],t));
   v:=v||jsonb_build_object('kind','anchor_project','prior_id',store_ref,'destination',anchor1,'knowledge_id',known1,'within_reach',false,'within_perception',false,'map_id',mapid,'frontier_fact',fid);
   effects:=pg_temp.economic_fact(move_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t);
   PERFORM pg_temp.reject(pg_temp.time_req(effects,ARRAY['event.emit','tycoon.inventory_move'],t));checks:=checks+1;
   q:=pg_temp.time_req(effects||pg_temp.frontier_effects(fid,projection,p,'instrument',jsonb_build_array(anchor1),'[]',jsonb_build_array(domain),mapid,'',move_ref::text,t),sc||ARRAY['tycoon.inventory_move'],t);receipt:=pg_temp.checked(q);
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=projection AND movement_id=move_ref AND stage>=10) AND NOT tycoon.inventory_stored(asset_ref,(SELECT revision FROM rpg.installation)) AND (tycoon.inventory_at(asset_ref,(SELECT revision FROM rpg.installation))).destination=anchor1 AND rpg.commit(q)=receipt,'actual physical projection linked to result and custody');checks:=checks+1;
  ELSIF target=11 THEN
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.frontier_effects(fid,route,p,'route',jsonb_build_array(anchor1,anchor2),'[]',jsonb_build_array(known1,known2),mapid,'','',t,true,false),sc,t));checks:=checks+1;
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.frontier_effects(fid,route,p,'route',jsonb_build_array(anchor1,anchor2),'[]',jsonb_build_array(known1,known2,projection),mapid,'','',t),sc,t));
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=route AND kind='route' AND stage>=11 AND snapshots#>>'{output,data,travel_authorized}'='false'),'actual reversible route without travel consent');checks:=checks+1;
  ELSE
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.frontier_effects(fid,composed,p,'inspect',jsonb_build_array(anchor1,anchor2),jsonb_build_array(law1),jsonb_build_array(known1,known2,k1),mapid,'','',t),sc,t));
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=composed AND frontier>=2),'actual earned expanded two-anchor composition');checks:=checks+1;
   IF current_stage<17 THEN
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.frontier_effects(gen_random_uuid(),gen_random_uuid(),p,'inspect',jsonb_build_array(anchor1,anchor2),jsonb_build_array(law1,law2),jsonb_build_array(known1,known2,k1,k2),mapid,'','',t),sc,t));checks:=checks+1;
   END IF;
  END IF;
 END LOOP;
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_frontier(f.id,f.revision,f.context_epoch,f.config_digest,ARRAY[insp,design,domain,projection,route,composed,gen_random_uuid()]);
 PERFORM rpg.require(jsonb_array_length(report->'results')=6 AND f.tick=t AND position('system.frontier:' in report::text)=0 AND NOT has_table_privilege('candidate_untrusted','tycoon.frontier_use','SELECT'),'six actual scoped results, no leaked snapshots or time change');checks:=checks+1;
 RAISE NOTICE 'candidate frontier checks=% passed; actual operation types=5; second frontier composed; synthetic milestone receipts=%; result bytes=%',checks,earned,octet_length(report::text);
END $$;

DO $$
DECLARE f rpg.installation%ROWTYPE;v jsonb;c jsonb;checks integer:=0;t bigint;num bigint;p uuid;prior_credits bigint;prior_revision bigint;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation;t:=f.tick;prior_revision:=f.revision;SELECT principal INTO STRICT p FROM tycoon.authority;SELECT count(*) INTO num FROM rpg.draws;
 v:=tycoon.read_monitor(f.id,f.revision,f.context_epoch,f.config_digest);c:=tycoon.cultivation_projection(f.revision+1,t);
 PERFORM rpg.require(v->>'status'='initialized' AND v->>'tick'=t::text AND v#>>'{cultivation,quantity}'=c->>'quantity' AND v#>>'{attributes,LUCK}'=tycoon.attribute_at('LUCK',f.revision+1,t)::text,'actual current attribute and cultivation monitoring');checks:=checks+1;
 PERFORM rpg.require(v#>>'{system,stage}'=tycoon.capability_stage(f.revision+1)::text AND (v#>>'{system,next_threshold}')::numeric>tycoon.ap_total(f.revision) AND v#>>'{accounting,portfolio_status}'='historical','actual current evolution and stale portfolio disclosure');checks:=checks+1;
 SELECT count(*) INTO prior_credits FROM tycoon.entitlement e WHERE e.principal=p AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant g WHERE g.credit_id=e.id);
 PERFORM rpg.require((v#>>'{system,credits,standard}')::bigint+(v#>>'{system,credits,premium}')::bigint+(v#>>'{system,credits,supreme}')::bigint=prior_credits,'exact outstanding reward credits');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.draw',jsonb_build_object('credit_id',(SELECT e.id FROM tycoon.entitlement e WHERE e.principal=p AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant g WHERE g.credit_id=e.id) ORDER BY e.tick,e.id LIMIT 1)),t)),ARRAY['tycoon.draw'],t));
 SELECT * INTO STRICT f FROM rpg.installation;
 v:=tycoon.read_monitor(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require((v#>>'{system,credits,standard}')::bigint+(v#>>'{system,credits,premium}')::bigint+(v#>>'{system,credits,supreme}')::bigint=prior_credits-1 AND f.tick=t AND (SELECT count(*) FROM rpg.draws)=num+3,'monitor follows actual changed state, no additional draws or time');checks:=checks+1;
 BEGIN PERFORM tycoon.read_monitor(f.id,prior_revision,f.context_epoch,f.config_digest);RAISE EXCEPTION 'stale monitor context accepted' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;checks:=checks+1;
 PERFORM rpg.require(NOT has_function_privilege('candidate_untrusted','tycoon.read_monitor(uuid,bigint,bigint,text)','EXECUTE') AND NOT(v?'config_digest') AND NOT(v?'missions') AND NOT(v?'future_packages') AND NOT(v?'world_threads'),'monitor closed disclosure and permissions');checks:=checks+1;
 PERFORM rpg.require(tycoon.read_monitor(f.id,f.revision,f.context_epoch,f.config_digest)=v AND (SELECT revision FROM rpg.installation)=f.revision AND (SELECT tick FROM rpg.installation)=t,'monitor read idempotent and nonmutating');checks:=checks+1;
 RAISE NOTICE 'candidate monitoring checks=% passed; exact current derived state, response bytes=%',checks,octet_length(v::text);
END $$;
