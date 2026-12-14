-- Phase 9I: concrete evidence-bound System operations, no automatic omniscience or unsupported travel.
-- Physical inventory custody/projection and higher frontier execution remain separate adapters.
CREATE TABLE tycoon.capability_use(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 kind text NOT NULL CHECK(kind IN('appraisal','remote_analysis','synthesis','workspace_create','workspace_research','anchor_map')),
 stage integer NOT NULL CHECK(stage>=1),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 output_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),input_ids uuid[] NOT NULL,workspace_id uuid REFERENCES rpg.records(id),
 evidence jsonb NOT NULL,input_snapshots jsonb NOT NULL,output_snapshot jsonb NOT NULL
);
CREATE INDEX capability_use_operation ON tycoon.capability_use(operation_id);
CREATE INDEX capability_use_principal ON tycoon.capability_use(principal,revision);
CREATE FUNCTION tycoon.capability_stage(rev bigint) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(max(stage),1) FROM tycoon.evolution_grant WHERE revision<rev
$$;
CREATE FUNCTION tycoon.capability_minimum(kind_value text) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE n integer;
BEGIN
 n:=CASE kind_value WHEN 'appraisal' THEN 1 WHEN 'remote_analysis' THEN 2 WHEN 'synthesis' THEN 3 WHEN 'workspace_create' THEN 4 WHEN 'workspace_research' THEN 4 WHEN 'anchor_map' THEN 6 END;
 PERFORM rpg.require(n IS NOT NULL,'unsupported System capability operation');RETURN n;
END $$;
CREATE FUNCTION tycoon.capability_terms(v jsonb,fact_ref uuid,p uuid,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE kind_value text:=v->>'kind';stage_value integer:=tycoon.capability_stage(rev);
 input_ref uuid;input_refs uuid[];subjects uuid[]:='{}';snap jsonb:='[]';r rpg.records%ROWTYPE;out_r rpg.records%ROWTYPE;workspace_ref uuid;w rpg.records%ROWTYPE;
 out_type text;subject_ref uuid;anchors uuid[];source_value text;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','kind','inputs','workspace_id','output_id','consent','safe','basis'],ARRAY['principal','kind','inputs','workspace_id','output_id','consent','safe','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require(v->>'principal'=p::text AND stage_value>=tycoon.capability_minimum(kind_value) AND v->'consent'='true'::jsonb AND v->'safe'='true'::jsonb AND jsonb_typeof(v->'inputs')='array','actual unlocked voluntary safe System capability required');
 SELECT coalesce(array_agg(x::uuid ORDER BY x),'{}') INTO input_refs FROM jsonb_array_elements_text(v->'inputs') x;
 PERFORM rpg.require(cardinality(input_refs)=(SELECT count(DISTINCT x) FROM unnest(input_refs) x) AND array_position(input_refs,NULL) IS NULL,'unique actual supplied source identities required');
 PERFORM rpg.require(CASE kind_value WHEN 'workspace_create' THEN cardinality(input_refs)=0 WHEN 'synthesis' THEN cardinality(input_refs)>=2 ELSE cardinality(input_refs)>=1 END,'required acquired sources missing');
 FOR input_ref IN SELECT unnest(input_refs) LOOP
  SELECT * INTO STRICT r FROM rpg.records WHERE id=input_ref AND NOT archived AND revision<rev;
  IF r.type='tycoon.knowledge' THEN
   PERFORM rpg.require(r.entity_id=p AND rpg.uint(r.data->'disclosed_tick')<=t,'actual acquired information required');
   PERFORM rpg.nonempty(r.data->>'claim');PERFORM rpg.nonempty(r.data->>'source');PERFORM rpg.nonempty(r.data->>'confidence');
   subject_ref:=(r.data->>'subject_id')::uuid;
  ELSIF r.type='tycoon.asset_title' AND kind_value IN('appraisal','remote_analysis','workspace_research') THEN
   subject_ref:=(r.data->>'asset_id')::uuid;
   PERFORM rpg.require(r.entity_id=p AND tycoon.title_visible(r.id,subject_ref::text,rev-1) AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=subject_ref AND e.type='tycoon.asset' AND NOT archived),'actual owned available nonliving sample required');
  ELSE RAISE EXCEPTION 'unsupported or unacquired source' USING ERRCODE='22023'; END IF;
  PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=subject_ref AND NOT archived),'actual known subject required');
  IF kind_value='anchor_map' THEN PERFORM rpg.require(r.type='tycoon.knowledge' AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=subject_ref AND e.type='tycoon.world_site' AND NOT archived),'actually known world anchor required');END IF;
  subjects:=array_append(subjects,subject_ref);snap:=snap||jsonb_build_array(to_jsonb(r));
 END LOOP;
 workspace_ref:=nullif(v->>'workspace_id','')::uuid;
 IF kind_value='workspace_research' THEN
  SELECT * INTO STRICT w FROM rpg.records WHERE id=workspace_ref AND type='tycoon.research_workspace' AND entity_id=p AND NOT archived AND revision<rev;
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use u WHERE u.kind='workspace_create' AND u.output_id=w.id AND u.principal=p AND u.revision<rev AND u.output_snapshot=to_jsonb(w)),'actual existing private research workspace required');
  snap:=snap||jsonb_build_array(to_jsonb(w));
 ELSE PERFORM rpg.require(workspace_ref IS NULL,'unrelated workspace cannot authorize capability');END IF;
 out_type:=CASE kind_value WHEN 'workspace_create' THEN 'tycoon.research_workspace' WHEN 'anchor_map' THEN 'tycoon.anchor_map' ELSE 'tycoon.knowledge' END;
 SELECT * INTO STRICT out_r FROM rpg.records WHERE id=(v->>'output_id')::uuid AND type=out_type AND entity_id=p AND NOT archived AND visibility='private' AND revision=rev;
 PERFORM rpg.require(NOT(out_r.id=ANY(input_refs)) AND out_r.id IS DISTINCT FROM workspace_ref,'result must be distinct actual output');
 source_value:='system.capability:'||fact_ref::text;
 IF out_type='tycoon.knowledge' THEN
  PERFORM rpg.require(out_r.data->>'source'=source_value AND out_r.data->>'disclosed_tick'=t::text AND (out_r.data->>'subject_id')::uuid=ANY(subjects),'actual result limited to supplied subject and operation');
  PERFORM rpg.nonempty(out_r.data->>'claim');PERFORM rpg.nonempty(out_r.data->>'confidence');
 ELSIF out_type='tycoon.research_workspace' THEN
  PERFORM rpg.require(out_r.data->>'source'=source_value AND out_r.data->'nonliving_only'='true'::jsonb AND out_r.data->'private_access'='true'::jsonb AND out_r.data->'reusable'='true'::jsonb,'actual safe reusable nonliving workspace required');
  PERFORM rpg.nonempty(out_r.data->>'description');
 ELSE
  SELECT coalesce(array_agg(x::uuid ORDER BY x),'{}') INTO anchors FROM jsonb_array_elements_text(out_r.data->'anchors') x;
  PERFORM rpg.require(out_r.data->>'source'=source_value AND out_r.data->'travel_authorized'='false'::jsonb AND anchors=ARRAY(SELECT DISTINCT x FROM unnest(subjects) x ORDER BY x),'map must contain exactly actual supplied known anchors, never confer travel authority');
  PERFORM rpg.nonempty(out_r.data->>'compatibility');PERFORM rpg.nonempty(out_r.data->>'limitations');
 END IF;
 RETURN jsonb_build_object('stage',stage_value,'input_ids',to_jsonb(input_refs),'workspace_id',workspace_ref,'input_snapshots',snap,'output_snapshot',to_jsonb(out_r));
END $$;
CREATE FUNCTION tycoon.use_capability(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;v jsonb;terms jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.use_capability');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.capability_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;terms:=tycoon.capability_terms(v,f.id,p,rev,t);
 INSERT INTO tycoon.capability_use VALUES(f.id,p,v->>'kind',(terms->>'stage')::integer,op,rev,t,(v->>'output_id')::uuid,ARRAY(SELECT x::uuid FROM jsonb_array_elements_text(terms->'input_ids') x),nullif(v->>'workspace_id','')::uuid,v,terms->'input_snapshots',terms->'output_snapshot');
 RETURN jsonb_build_object('status','executed','output_id',v->>'output_id');
END $$;
CREATE FUNCTION tycoon.capability_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;u tycoon.capability_use%ROWTYPE;f rpg.events%ROWTYPE;terms jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.progress_origin;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR u IN SELECT * FROM tycoon.capability_use WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=u.id AND type='tycoon.capability_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=u.tick;
  terms:=tycoon.capability_terms(f.data,f.id,p,rev,u.tick);
  PERFORM rpg.require(u.revision=rev AND u.principal=p AND u.kind=f.data->>'kind' AND u.stage=(terms->>'stage')::integer AND u.output_id::text=f.data->>'output_id' AND u.workspace_id IS NOT DISTINCT FROM nullif(f.data->>'workspace_id','')::uuid AND to_jsonb(u.input_ids)=terms->'input_ids' AND u.evidence=f.data AND u.input_snapshots=terms->'input_snapshots' AND u.output_snapshot=terms->'output_snapshot','capability receipt and source coverage mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.capability_use WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.use_capability'),'capability action coverage mismatch');
 -- Closed output namespace: no raw creation, patch or archive bypass for these results.
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.revision=rev AND (r.type IN('tycoon.research_workspace','tycoon.anchor_map') OR (r.type='tycoon.knowledge' AND r.data->>'source' LIKE 'system.capability:%') OR EXISTS(SELECT 1 FROM tycoon.capability_use x WHERE x.output_id=r.id)) AND NOT EXISTS(SELECT 1 FROM tycoon.capability_use x WHERE x.output_id=r.id AND x.operation_id=op AND x.output_snapshot=to_jsonb(r))),'unlinked or mutated System capability result');
 RETURN jsonb_build_object('status','ok','capabilities',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.capability_use x WHERE operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_capability_result(i uuid,rev bigint,epoch bigint,cfg text,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;u tycoon.capability_use%ROWTYPE;results jsonb:='[]';data_value jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 PERFORM rpg.require(ids IS NOT NULL AND cardinality(ids)<=200 AND array_position(ids,NULL) IS NULL,'exact targeted result selection required');
 FOR u IN SELECT * FROM tycoon.capability_use WHERE principal=p AND output_id=ANY(ids) ORDER BY revision,id LOOP
  data_value:=u.output_snapshot->'data';
  IF u.kind='workspace_create' THEN data_value:=jsonb_build_object('description',data_value->'description','nonliving_only',true,'reusable',true);
  ELSIF u.kind='anchor_map' THEN data_value:=jsonb_build_object('anchors',data_value->'anchors','compatibility',data_value->'compatibility','limitations',data_value->'limitations','travel_authorized',false);
  ELSE data_value:=jsonb_build_object('subject_id',data_value->'subject_id','claim',data_value->'claim','confidence',data_value->'confidence');END IF;
  results:=results||jsonb_build_array(jsonb_build_object('output_id',u.output_id,'kind',u.kind,'result',data_value));
 END LOOP;
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'results',results);
END $$;
ALTER TABLE tycoon.capability_use ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.capability_use FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.use_capability','tycoon','tycoon.use_capability(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
