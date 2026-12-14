-- Actual synthetic milestone evidence and shared AP/evolution; no private narrative.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.progress_origin);t bigint:=(SELECT tick FROM rpg.installation);rev bigint;
 w uuid:=gen_random_uuid();inv uuid:=gen_random_uuid();issuer uuid:=gen_random_uuid();fid uuid;v jsonb;q jsonb;receipt jsonb;
 old_ap numeric;old_stage integer;new_ap numeric;expected_stage integer;terms jsonb;checks integer:=0;source_ref uuid;controlled_issuer uuid;
 sc text[]:=ARRAY['event.emit','tycoon.achievement'];
BEGIN
 -- The prior cultivation suite performed three actual major realm transitions.
 PERFORM rpg.require((SELECT count(*) FROM tycoon.milestone_achievement WHERE family='C')=3 AND (SELECT sum(ap) FROM tycoon.milestone_achievement WHERE family='C')=13 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind='milestone_achievement')=5,'automatic actual major realm first attainments');checks:=checks+1;
 PERFORM rpg.require(tycoon.milestone_realm_terms(11)=6 AND tycoon.milestone_terms('K',6)->>'ap'='243','continuing achievement terms');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('entity.create',jsonb_build_object('id',w,'type','tycoon.world_site','label','synthetic distinct world','visibility','private'),t),pg_temp.at_effect('entity.create',jsonb_build_object('id',inv,'type','tycoon.invention','label','synthetic actual original creation','visibility','private'),t),pg_temp.at_effect('entity.create',jsonb_build_object('id',issuer,'type','tycoon.organization','label','synthetic independent institution','visibility','private'),t)),ARRAY['entity.create'],t));
 rev:=(SELECT revision FROM rpg.installation);old_ap:=tycoon.ap_total(rev);old_stage:=coalesce((SELECT max(stage) FROM tycoon.evolution_grant),1);
 v:=jsonb_build_object('principal',p,'family','D','subject_id',w,'issuer_id','','standing_key','','classification','inhabited','basis','synthetic established distinct world evidence','original',true);
 fid:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.mission_effect(fid,'tycoon.milestone_fact','tycoon.achievement',v,t),sc,t);receipt:=pg_temp.checked(q);
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.milestone_achievement WHERE family='D' AND source_id=fid AND ap=9) AND rpg.commit(q)=receipt,'distinct actual world award and exact retry');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v,t),sc,t));checks:=checks+1;
 v:=jsonb_build_object('principal',p,'family','I','subject_id',p,'issuer_id',issuer,'standing_key','synthetic standing milestone','classification','national','basis','synthetic independent institutional award evidence','original',true);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v||jsonb_build_object('issuer_id',p),t),sc,t));checks:=checks+1;
 SELECT owner_id INTO STRICT controlled_issuer FROM tycoon.control LIMIT 1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v||jsonb_build_object('issuer_id',controlled_issuer),t),sc,t));checks:=checks+1;
 fid:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.mission_effect(fid,'tycoon.milestone_fact','tycoon.achievement',v,t),sc,t));
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.milestone_achievement WHERE family='I' AND source_id=fid AND ap=9),'independent recognition first award');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v,t),sc,t));checks:=checks+1;
 v:=jsonb_build_object('principal',p,'family','K','subject_id',inv,'issuer_id','','standing_key','','classification','foundational_law','basis','synthetic verified original invention, not acquired blueprint','original',true);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v||'{"original":false}',t),sc,t));checks:=checks+1;
 fid:=gen_random_uuid();PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.mission_effect(fid,'tycoon.milestone_fact','tycoon.achievement',v,t),sc,t));
 rev:=(SELECT revision FROM rpg.installation);new_ap:=tycoon.ap_total(rev);
 PERFORM rpg.require(new_ap=old_ap+261 AND EXISTS(SELECT 1 FROM tycoon.milestone_achievement WHERE family='K' AND source_id=fid AND ap=243),'actual original creation and combined AP');checks:=checks+1;
 expected_stage:=old_stage+1;
 LOOP terms:=tycoon.evolution_terms(expected_stage);EXIT WHEN new_ap<(terms->>'threshold')::numeric;
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.evolution_grant WHERE stage=expected_stage AND threshold=(terms->>'threshold')::numeric),'all crossed evolution stages');
  expected_stage:=expected_stage+1;
 END LOOP;
 PERFORM rpg.require((SELECT max(stage) FROM tycoon.evolution_grant)=expected_stage-1 AND NOT EXISTS(SELECT 1 FROM tycoon.evolution_grant g WHERE NOT EXISTS(SELECT 1 FROM tycoon.entitlement e WHERE e.source_kind='evolution' AND e.source_id=g.id)),'exact cumulative evolution coverage');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.mission_effect(gen_random_uuid(),'tycoon.milestone_fact','tycoon.achievement',v,t),sc,t));checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.milestone_achievement','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.achievement(jsonb,jsonb)','EXECUTE'),'private milestone authority');checks:=checks+1;
 RAISE NOTICE 'candidate milestone checks=% passed; automatic realm and qualitative families, shared AP verified',checks;
END $$;
