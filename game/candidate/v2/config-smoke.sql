-- Exact proposed production configuration checked at design zero only; rollback all state.
BEGIN;
CREATE TEMP TABLE proposal(doc jsonb);
INSERT INTO proposal VALUES(:'proposal'::jsonb);
DO $$
DECLARE m jsonb:=(SELECT doc FROM proposal);bad jsonb;i uuid:=gen_random_uuid();x jsonb;f rpg.installation%ROWTYPE;q jsonb;
BEGIN
 PERFORM rpg.require(m#>>'{modules,tycoon,config,generator_digest}'=(SELECT rpg.digest(doc) FROM tycoon.generator_config) AND m#>>'{modules,tycoon,config,pool_digest}'=(SELECT rpg.digest(doc) FROM tycoon.catalog) AND m#>>'{modules,tycoon,config,adapter_digest}'=(SELECT rpg.digest(doc) FROM tycoon.adapter_catalog),'exact proposed source digests');
 bad:=jsonb_set(m,'{modules,tycoon,config,generator_digest}',to_jsonb(repeat('0',64)));
 BEGIN
  PERFORM rpg.initialize(i,bad,'synthetic wrong generator digest');
  RAISE EXCEPTION 'wrong digest unexpectedly accepted' USING ERRCODE='PZ099';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 x:=rpg.initialize(i,m,'synthetic proposal design-only validation');
 SELECT * INTO STRICT f FROM rpg.installation;
 PERFORM rpg.require(f.id=i AND f.lifecycle='design' AND f.revision=0 AND f.tick=0 AND f.context_epoch=0 AND f.config=m AND f.config_digest=rpg.digest(m) AND NOT EXISTS(SELECT 1 FROM rpg.operations) AND NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM tycoon.entitlement) AND NOT EXISTS(SELECT 1 FROM rpg.draws) AND NOT EXISTS(SELECT 1 FROM rpg.streams WHERE name IN('tycoon.family','tycoon.entry')) AND EXISTS(SELECT 1 FROM rpg.modules WHERE name='tycoon' AND version='0.3.0-candidate'),'exact design-zero production proposal identity');
 q:=jsonb_build_object('installation_id',i,'interface_version',1,'core_version',f.core_version,'request_id',gen_random_uuid(),'expected_revision','0','context_epoch','0','config_digest',f.config_digest,'authorization',jsonb_build_object('reference','synthetic no activation','max_tick','0','scopes',jsonb_build_array('tycoon.draw'),'mandates','[]'::jsonb),'target_tick','0','effects',jsonb_build_array(jsonb_build_object('action','tycoon.draw','tick','0','args',jsonb_build_object('credit_id',gen_random_uuid()))));
 BEGIN
  PERFORM rpg.commit(q);
  RAISE EXCEPTION 'inactive proposal unexpectedly accepted gameplay' USING ERRCODE='PZ099';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations) AND (SELECT revision FROM rpg.installation)=0,'inactive rejection changed state');
 RAISE NOTICE 'exact v2 production proposal validated at design zero, digest=%; inactive gameplay rejected',f.config_digest;
END $$;
ROLLBACK;
