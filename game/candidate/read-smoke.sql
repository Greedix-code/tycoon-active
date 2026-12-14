-- Synthetic only; exercises the actual pinned core record/visibility paths.
DO $$
DECLARE f rpg.installation%ROWTYPE; a uuid:=gen_random_uuid(); b uuid:=(SELECT principal FROM tycoon.authority);
 visible_id uuid:=gen_random_uuid(); private_id uuid:=gen_random_uuid(); hidden_owner_id uuid:=gen_random_uuid();
 archived_id uuid:=gen_random_uuid(); missing_id uuid:=gen_random_uuid(); ids uuid[]; v jsonb; g jsonb; d jsonb;
 n bigint; c bigint; t bigint; checks integer:=0; cfg text;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation;
 t:=f.tick;
 d:=jsonb_build_object('counterparty_id',a::text,'observed','disclosed fixture fact','private_belief','PRIVATE_SENTINEL','commitments',jsonb_build_array(jsonb_build_object('hidden','NESTED_SENTINEL')));
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(
 pg_temp.at_effect('entity.create',jsonb_build_object('id',a,'type','tycoon.actor','label','synthetic disclosed actor','visibility','player'),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',visible_id,'type','tycoon.relationship','entity_id',a,'schema_version',1,'visibility','player','data',d),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',private_id,'type','tycoon.relationship','entity_id',a,'schema_version',1,'visibility','private','data',d),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',hidden_owner_id,'type','tycoon.relationship','entity_id',b,'schema_version',1,'visibility','player','data',d),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',archived_id,'type','tycoon.relationship','entity_id',a,'schema_version',1,'visibility','player','data',d),t)
 ),ARRAY['entity.create','record.create'],t));
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.archive',jsonb_build_object('id',archived_id,'expected_revision',(SELECT revision::text FROM rpg.records WHERE id=archived_id)),t)),ARRAY['record.archive'],t));
 SELECT * INTO STRICT f FROM rpg.installation;
 ids:=ARRAY[visible_id,private_id,hidden_owner_id,archived_id,missing_id];
 n:=(SELECT count(*) FROM rpg.events); c:=(SELECT count(*) FROM rpg.draws); cfg:=f.config_digest;
 v:=tycoon.read_player(f.id,f.revision,f.context_epoch,cfg,ids);
 PERFORM rpg.require(v=jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'records',jsonb_build_array(jsonb_build_object('id',visible_id,'type','tycoon.relationship','data',jsonb_build_object('counterparty_id',a::text,'observed','disclosed fixture fact')))),'player exact projection');
 checks:=checks+1;
 PERFORM rpg.require(position('PRIVATE_SENTINEL' in v::text)=0 AND position('NESTED_SENTINEL' in v::text)=0 AND NOT(v?'missing_ids') AND NOT(v?'modules') AND NOT(v?'pending'),'player leak');checks:=checks+1;
 g:=tycoon.read_gm(f.id,f.revision,f.context_epoch,cfg,ids);
 PERFORM rpg.require(jsonb_array_length(g->'records')=4 AND g->'missing_ids'=jsonb_build_array(missing_id) AND position('NESTED_SENTINEL' in g::text)>0,'GM exact selection and missing route');checks:=checks+1;
 PERFORM rpg.require(tycoon.read_player(f.id,f.revision,f.context_epoch,cfg,ARRAY[]::uuid[])->'records'='[]' AND tycoon.player_fields('tycoon.mandate')=ARRAY[]::text[] AND tycoon.player_fields('future.nested')=ARRAY[]::text[],'empty and closed default projection');checks:=checks+1;
 BEGIN PERFORM tycoon.read_player(f.id,f.revision-1,f.context_epoch,cfg,ids); RAISE EXCEPTION 'stale revision accepted' USING ERRCODE='PZ099'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END; checks:=checks+1;
 BEGIN PERFORM tycoon.read_gm(f.id,f.revision,f.context_epoch+1,cfg,ids); RAISE EXCEPTION 'wrong epoch accepted' USING ERRCODE='PZ099'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END; checks:=checks+1;
 BEGIN PERFORM tycoon.read_player(f.id,f.revision,f.context_epoch,'wrong',ids); RAISE EXCEPTION 'wrong config accepted' USING ERRCODE='PZ099'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END; checks:=checks+1;
 BEGIN PERFORM tycoon.read_player(gen_random_uuid(),f.revision,f.context_epoch,cfg,ids); RAISE EXCEPTION 'wrong installation accepted' USING ERRCODE='PZ099'; EXCEPTION WHEN no_data_found THEN NULL; END; checks:=checks+1;
 BEGIN PERFORM tycoon.read_player(f.id,f.revision,f.context_epoch,cfg,array_fill(a,ARRAY[201])); RAISE EXCEPTION 'oversize selection accepted' USING ERRCODE='PZ099'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END; checks:=checks+1;
 BEGIN PERFORM tycoon.read_gm(f.id,f.revision,f.context_epoch,cfg,ARRAY[NULL::uuid]); RAISE EXCEPTION 'null selection accepted' USING ERRCODE='PZ099'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END; checks:=checks+1;
 PERFORM rpg.require(NOT has_schema_privilege('candidate_untrusted','tycoon','USAGE') AND NOT has_function_privilege('candidate_untrusted','tycoon.read_gm(uuid,bigint,bigint,text,uuid[],bigint,integer)','EXECUTE') AND NOT has_function_privilege('candidate_untrusted','tycoon.read_player(uuid,bigint,bigint,text,uuid[])','EXECUTE'),'candidate read ACL');checks:=checks+1;
 PERFORM rpg.require((SELECT revision FROM rpg.installation)=f.revision AND (SELECT tick FROM rpg.installation)=f.tick AND (SELECT count(*) FROM rpg.events)=n AND (SELECT count(*) FROM rpg.draws)=c,'reads changed authority or time');checks:=checks+1;
 RAISE NOTICE 'candidate targeted retrieval checks=% passed; player response bytes=%',checks,octet_length(v::text);
END $$;
