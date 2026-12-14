-- Isolated proposal validation only. No actual campaign entity, state, or deployment.
CREATE TEMP TABLE production_manifest(doc jsonb);
INSERT INTO production_manifest VALUES(:'manifest'::jsonb);
DO $$
DECLARE m jsonb:=(SELECT doc FROM production_manifest); i uuid:=gen_random_uuid(); f rpg.installation%ROWTYPE; c jsonb; q jsonb; bad jsonb; n integer:=0;
BEGIN
 -- Production cannot opt out of strict opening. Negative initialization rolls back.
 BEGIN
  PERFORM rpg.initialize(i,jsonb_set(m,'{modules,tycoon,config,genesis_required}','false'),'synthetic denied non-strict production');
  RAISE EXCEPTION 'non-strict production unexpectedly allowed' USING ERRCODE='PZ099';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.installation),'negative initialization mutation');n:=n+1;
 BEGIN
  PERFORM rpg.initialize(i,m,'synthetic exact production proposal');
  SELECT * INTO STRICT f FROM rpg.installation;
  PERFORM rpg.require(f.lifecycle='design' AND f.revision=0 AND f.tick=0 AND f.context_epoch=0 AND f.config=m AND f.config_digest=rpg.digest(m),'exact production zero state');n:=n+1;
  c:=jsonb_build_object('installation_id',i,'config_digest',f.config_digest,'authorization',jsonb_build_object('scopes',jsonb_build_array('tycoon.draw')));
  BEGIN PERFORM tycoon.guard(c,'tycoon.draw'); RAISE EXCEPTION 'design write guard unexpectedly allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  PERFORM rpg.set_lifecycle(i,0,0,'design','testing','synthetic mismatched mode',gen_random_uuid());
  BEGIN PERFORM tycoon.guard(c,'tycoon.draw'); RAISE EXCEPTION 'production testing write allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  BEGIN PERFORM tycoon.read_context(i,0,1,f.config_digest); RAISE EXCEPTION 'production testing read allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  BEGIN PERFORM rpg.set_lifecycle(i,0,1,'testing','active','synthetic invalid promotion',gen_random_uuid()); RAISE EXCEPTION 'testing promoted active' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  RAISE EXCEPTION 'discard mismatched fixture' USING ERRCODE='PZ020';
 EXCEPTION WHEN SQLSTATE 'PZ020' THEN NULL;END;
 BEGIN
  PERFORM rpg.initialize(i,m,'synthetic exact production proposal');
  SELECT * INTO STRICT f FROM rpg.installation;
  c:=jsonb_build_object('installation_id',i,'config_digest',f.config_digest,'authorization',jsonb_build_object('scopes',jsonb_build_array('tycoon.draw')));
  PERFORM rpg.set_lifecycle(i,0,0,'design','active','synthetic isolated lifecycle contract ONLY',gen_random_uuid());
  PERFORM tycoon.guard(c,'tycoon.draw');
  PERFORM tycoon.read_context(i,0,1,f.config_digest);n:=n+1;
  BEGIN PERFORM tycoon.guard(c,'tycoon.payment');RAISE EXCEPTION 'unscoped write allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  BEGIN PERFORM tycoon.guard(jsonb_set(c,'{config_digest}',to_jsonb('wrong'::text)),'tycoon.draw');RAISE EXCEPTION 'wrong digest write allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  BEGIN PERFORM tycoon.read_context(i,1,1,f.config_digest);RAISE EXCEPTION 'stale revision read allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  q:=jsonb_build_object('installation_id',i,'interface_version',1,'core_version',f.core_version,'request_id',gen_random_uuid(),'expected_revision','0','context_epoch','1','config_digest',f.config_digest,'authorization',jsonb_build_object('reference','synthetic partial opening denial','max_tick','0','scopes',jsonb_build_array('entity.create'),'mandates','[]'::jsonb),'target_tick','0','effects',jsonb_build_array(jsonb_build_object('action','entity.create','tick','0','args',jsonb_build_object('id',gen_random_uuid(),'type','tycoon.actor','label','synthetic rejected partial opening','visibility','private'))));
  BEGIN PERFORM rpg.commit(q);RAISE EXCEPTION 'incomplete production opening accepted' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM rpg.operations) AND (SELECT revision FROM rpg.installation)=0,'partial opening rollback');n:=n+1;
  PERFORM rpg.set_lifecycle(i,0,1,'active','paused','synthetic pause contract',gen_random_uuid());
  PERFORM tycoon.read_context(i,0,2,f.config_digest);
  BEGIN PERFORM tycoon.guard(c,'tycoon.draw');RAISE EXCEPTION 'paused write allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  RAISE EXCEPTION 'discard production fixture' USING ERRCODE='PZ020';
 EXCEPTION WHEN SQLSTATE 'PZ020' THEN NULL;END;
 BEGIN
  bad:=jsonb_set(m,'{modules,tycoon,config,mode}',to_jsonb('candidate-testing-only'::text));
  PERFORM rpg.initialize(i,bad,'synthetic testing manifest');
  SELECT * INTO STRICT f FROM rpg.installation;
  c:=jsonb_build_object('installation_id',i,'config_digest',f.config_digest,'authorization',jsonb_build_object('scopes',jsonb_build_array('tycoon.draw')));
  PERFORM rpg.set_lifecycle(i,0,0,'design','active','synthetic mismatch',gen_random_uuid());
  BEGIN PERFORM tycoon.guard(c,'tycoon.draw');RAISE EXCEPTION 'testing mode active write allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;
  BEGIN PERFORM tycoon.read_context(i,0,1,f.config_digest);RAISE EXCEPTION 'testing mode active read allowed' USING ERRCODE='PZ099';EXCEPTION WHEN SQLSTATE '22023' THEN NULL;END;n:=n+1;
  RAISE EXCEPTION 'discard test mode mismatch fixture' USING ERRCODE='PZ020';
 EXCEPTION WHEN SQLSTATE 'PZ020' THEN NULL;END;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.installation) AND NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM rpg.operations),'all isolated lifecycle fixtures discarded');
 RAISE NOTICE 'T24 PRODUCTION PROPOSAL GUARDS PASSED: checks=%; strict opening enforced; all fixtures discarded; manifest digest=%',n,rpg.digest(m);
END $$;
