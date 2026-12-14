-- Phase 9D candidate read interfaces. Trusted invoker only; no public grants.
-- Do not make private GM reads or raw engine player_view available to a player role.
CREATE FUNCTION tycoon.read_context(i uuid,rev bigint,epoch bigint,cfg text) RETURNS rpg.installation
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i;
 PERFORM rpg.require((f.revision=rev AND f.context_epoch=epoch AND f.config_digest=cfg
  AND ((f.lifecycle='testing' AND f.config#>>'{modules,tycoon,config,mode}'='candidate-testing-only') OR (f.lifecycle IN ('active','paused') AND f.config#>>'{modules,tycoon,config,mode}'='production' AND f.config#>'{modules,tycoon,config,genesis_required}'='true'::jsonb))) IS TRUE,
  'wrong or stale campaign read context');
 RETURN f;
END $$;
CREATE FUNCTION tycoon.read_gm(i uuid,rev bigint,epoch bigint,cfg text,ids uuid[],through_tick bigint DEFAULT NULL,task_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; v jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);
 PERFORM rpg.require(ids IS NOT NULL AND cardinality(ids)<=200 AND array_position(ids,NULL) IS NULL,'invalid exact record selection');
 v:=rpg.load(i,ids,through_tick,task_limit);
 RETURN v||jsonb_build_object('missing_ids',(SELECT coalesce(jsonb_agg(DISTINCT x ORDER BY x),'[]') FROM unnest(ids) x
  WHERE NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.id=x)));
END $$;
-- Explicit scalar disclosure contract. An upstream top-level allowlist is not a recursive sanitizer.
-- Types added to the manifest do not automatically become eligible for disclosure.
CREATE FUNCTION tycoon.player_fields(typ text) RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE typ
 WHEN 'tycoon.character' THEN ARRAY['display_name','age','condition','appearance','summary']
 WHEN 'tycoon.objective' THEN ARRAY['objective','status']
 WHEN 'tycoon.knowledge' THEN ARRAY['subject_id','claim','source','confidence']
 WHEN 'tycoon.relationship' THEN ARRAY['counterparty_id','observed']
 WHEN 'tycoon.asset_title' THEN ARRAY['asset_id','ownership_fraction','control','description','denomination']
 ELSE ARRAY[]::text[] END
$$;
CREATE FUNCTION tycoon.read_player(i uuid,rev bigint,epoch bigint,cfg text,ids uuid[])
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; src jsonb; item jsonb; field text; clean jsonb; out_records jsonb:='[]';
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);
 PERFORM rpg.require(ids IS NOT NULL AND cardinality(ids)<=200 AND array_position(ids,NULL) IS NULL,'invalid exact record selection');
 src:=rpg.player_view(i,ids);
 FOR item IN SELECT value FROM jsonb_array_elements(src->'records') LOOP
  IF cardinality(tycoon.player_fields(item->>'type'))=0 THEN CONTINUE; END IF;
  IF item->>'type'='tycoon.asset_title' AND NOT tycoon.title_visible((item->>'id')::uuid,item#>>'{data,asset_id}',rev) THEN CONTINUE; END IF;
  clean:='{}';
  FOREACH field IN ARRAY tycoon.player_fields(item->>'type') LOOP
   IF item->'data'?field AND jsonb_typeof(item->'data'->field) IN ('string','number','boolean') THEN
    clean:=clean||jsonb_build_object(field,item->'data'->field);
   END IF;
  END LOOP;
  out_records:=out_records||jsonb_build_array(jsonb_build_object('id',item->'id','type',item->'type','data',clean));
 END LOOP;
 -- No missing-ID diagnostics, private owner metadata, task payloads, config, operations or receipts.
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'records',out_records);
END $$;
REVOKE ALL ON FUNCTION tycoon.read_context(uuid,bigint,bigint,text),tycoon.read_gm(uuid,bigint,bigint,text,uuid[],bigint,integer),tycoon.player_fields(text),tycoon.read_player(uuid,bigint,bigint,text,uuid[]) FROM PUBLIC;
