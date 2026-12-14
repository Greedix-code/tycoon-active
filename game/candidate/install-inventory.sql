-- Candidate physical inventory: append-only custody of actual individually identified portable assets.
CREATE TABLE tycoon.inventory_step(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),asset_id uuid NOT NULL REFERENCES rpg.entities(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 prior_id uuid UNIQUE REFERENCES tycoon.inventory_step(id),kind text NOT NULL CHECK(kind IN('store','withdraw','project','anchor_project')),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 title_id uuid NOT NULL REFERENCES tycoon.title_step(id),profile_id uuid NOT NULL REFERENCES rpg.records(id),
 destination uuid REFERENCES rpg.entities(id),stage integer NOT NULL CHECK(stage>=1),frozen_condition jsonb NOT NULL,evidence jsonb NOT NULL,
 CHECK((kind='store')=(destination IS NULL)),UNIQUE(asset_id,revision)
);
CREATE UNIQUE INDEX inventory_initial ON tycoon.inventory_step(asset_id) WHERE prior_id IS NULL;
CREATE INDEX inventory_history ON tycoon.inventory_step(asset_id,revision DESC);
CREATE INDEX inventory_operation ON tycoon.inventory_step(operation_id);
CREATE FUNCTION tycoon.inventory_at(a uuid,rev bigint) RETURNS tycoon.inventory_step LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT s FROM tycoon.inventory_step s WHERE s.asset_id=a AND s.revision<=rev ORDER BY revision DESC LIMIT 1
$$;
CREATE FUNCTION tycoon.inventory_stored(a uuid,rev bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((tycoon.inventory_at(a,rev)).kind='store',false)
$$;
CREATE FUNCTION tycoon.inventory_terms(v jsonb,p uuid,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a uuid;old tycoon.inventory_step%ROWTYPE;title_row tycoon.title_step%ROWTYPE;r rpg.records%ROWTYPE;k rpg.records%ROWTYPE;
 kind_value text:=v->>'kind';stage_value integer:=tycoon.capability_stage(rev);dest uuid;condition_value jsonb;maprow rpg.records%ROWTYPE;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','asset_id','prior_id','kind','profile_id','destination','knowledge_id','consent','safe','accessible','within_reach','within_perception','basis','map_id','frontier_fact'],ARRAY['principal','asset_id','prior_id','kind','profile_id','destination','knowledge_id','consent','safe','accessible','within_reach','within_perception','basis']);
 PERFORM rpg.nonempty(v->>'basis');a:=(v->>'asset_id')::uuid;
 PERFORM rpg.require(v->>'principal'=p::text AND v->'consent'='true'::jsonb AND v->'safe'='true'::jsonb AND v->'accessible'='true'::jsonb AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=a AND e.type='tycoon.asset' AND NOT archived),'actual safe voluntary physical custody required');
 old:=tycoon.inventory_at(a,rev-1);title_row:=tycoon.title_at(a,rev-1);
 PERFORM rpg.require(title_row.id IS NOT NULL AND title_row.to_owner=p AND nullif(v->>'prior_id','')::uuid IS NOT DISTINCT FROM old.id,'actual personally owned item and current custody chain required');
 r:=tycoon.private_record((v->>'profile_id')::uuid,'tycoon.portable_item');
 PERFORM rpg.require(r.entity_id=a AND r.data->'nonliving'='true'::jsonb AND r.data->'portable'='true'::jsonb AND r.data->'compatible'='true'::jsonb,'actual compatible nonliving portable item required, not an ownership record or domain');
 PERFORM rpg.nonempty(r.data->>'name');PERFORM rpg.nonempty(r.data->>'category');PERFORM rpg.nonempty(r.data->>'condition');PERFORM rpg.nonempty(r.data->>'basis');
 PERFORM rpg.require(kind_value='anchor_project' OR (NOT(v?'map_id') AND NOT(v?'frontier_fact')),'unrelated frontier fields');
 IF kind_value='store' THEN
  PERFORM rpg.require((old.id IS NULL OR old.kind<>'store') AND v->>'destination'='' AND v->>'knowledge_id'='' AND v->'within_reach'='true'::jsonb,'item must actually be present for storage, not already stored');
  -- At entry the exact physical condition is frozen; no elapsed-time deterioration is applied.
  PERFORM rpg.require(r.revision=rev,'actual new current condition snapshot required for storage');
  condition_value:=to_jsonb(r);
 ELSIF kind_value IN('withdraw','project','anchor_project') THEN
  PERFORM rpg.require(old.kind='store' AND old.profile_id=r.id AND old.frozen_condition=to_jsonb(r) AND old.title_id=title_row.id,'stored condition/title must remain unchanged');
  dest:=(v->>'destination')::uuid;k:=tycoon.private_record((v->>'knowledge_id')::uuid,'tycoon.knowledge');
  PERFORM rpg.require(k.entity_id=p AND k.revision<rev AND k.data->>'subject_id'=dest::text AND rpg.uint(k.data->'disclosed_tick')<=t AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=dest AND e.type=CASE WHEN kind_value='anchor_project' THEN 'tycoon.world_site' ELSE 'tycoon.place' END AND NOT archived),'actual known safe placement location required');
  IF kind_value='withdraw' THEN PERFORM rpg.require(v->'within_reach'='true'::jsonb,'ordinary retrieval requires safe direct placement');
  ELSIF kind_value='anchor_project' THEN
   SELECT * INTO STRICT maprow FROM rpg.records WHERE id=(v->>'map_id')::uuid AND entity_id=p AND type='tycoon.anchor_map' AND revision<rev AND NOT archived;
   PERFORM rpg.require(stage_value>=10 AND r.data->'tool'='true'::jsonb AND v->>'frontier_fact'<>'' AND maprow.data->'anchors'?dest::text AND EXISTS(SELECT 1 FROM tycoon.capability_use u WHERE u.output_id=maprow.id AND u.kind='anchor_map' AND u.output_snapshot=to_jsonb(maprow)),'actual earned known-anchor instrument projection required');
  ELSE PERFORM rpg.require(stage_value>=5 AND v->'within_perception'='true'::jsonb AND r.data->'tool'='true'::jsonb,'earned projection of stored nonliving tool within perception required');END IF;
  condition_value:=old.frozen_condition;
 ELSE RAISE EXCEPTION 'unsupported inventory operation' USING ERRCODE='22023'; END IF;
 RETURN jsonb_build_object('title_id',title_row.id,'stage',stage_value,'destination',dest,'condition',condition_value);
END $$;
CREATE FUNCTION tycoon.inventory_move(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid;f rpg.events%ROWTYPE;v jsonb;q jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.inventory_move');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.inventory_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.inventory_terms(v,p,rev,t);
 INSERT INTO tycoon.inventory_step VALUES(f.id,(v->>'asset_id')::uuid,p,nullif(v->>'prior_id','')::uuid,v->>'kind',op,rev,t,(q->>'title_id')::uuid,(v->>'profile_id')::uuid,nullif(q->>'destination','')::uuid,(q->>'stage')::integer,q->'condition',v);
 RETURN jsonb_build_object('status',CASE v->>'kind' WHEN 'store' THEN 'stored' ELSE 'placed' END,'asset_id',v->>'asset_id');
END $$;
CREATE FUNCTION tycoon.inventory_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;s tycoon.inventory_step%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR s IN SELECT * FROM tycoon.inventory_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=s.id AND type='tycoon.inventory_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=s.tick;
  q:=tycoon.inventory_terms(f.data,p,rev,s.tick);
  PERFORM rpg.require(s.revision=rev AND s.principal=p AND s.asset_id::text=f.data->>'asset_id' AND s.prior_id IS NOT DISTINCT FROM nullif(f.data->>'prior_id','')::uuid AND s.kind=f.data->>'kind' AND s.profile_id::text=f.data->>'profile_id' AND s.title_id::text=q->>'title_id' AND s.stage=(q->>'stage')::integer AND s.destination IS NOT DISTINCT FROM nullif(q->>'destination','')::uuid AND s.frozen_condition=q->'condition' AND s.evidence=f.data,'inventory custody evidence mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.inventory_step WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.inventory_move'),'inventory action coverage mismatch');
 -- Prevent raw profile mutation, disposal or title change of stored item, including in the same operation.
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.type='tycoon.portable_item' AND r.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.inventory_step x WHERE x.profile_id=r.id AND x.kind='store' AND x.operation_id=op AND x.frozen_condition=to_jsonb(r))),'unlinked physical condition mutation');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.title_step x WHERE x.operation_id=op AND (tycoon.inventory_stored(x.asset_id,rev-1) OR EXISTS(SELECT 1 FROM tycoon.inventory_step y WHERE y.asset_id=x.asset_id AND y.operation_id=op))),'withdraw stored item before separate title transfer');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.entities e WHERE e.revision=rev AND e.archived AND (tycoon.inventory_stored(e.id,rev-1) OR tycoon.inventory_stored(e.id,rev))),'stored asset cannot be archived');
 RETURN jsonb_build_object('status','ok','inventory',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.inventory_step x WHERE x.operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_inventory(i uuid,rev bigint,epoch bigint,cfg text,after_asset uuid DEFAULT NULL,limit_value integer DEFAULT 50) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;items jsonb;last_id uuid;more boolean;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.authority;
 PERFORM rpg.require(limit_value BETWEEN 1 AND 200,'invalid inventory page size');
 WITH latest AS (SELECT DISTINCT ON(s.asset_id) s.* FROM tycoon.inventory_step s WHERE s.principal=p AND s.revision<=rev AND (after_asset IS NULL OR s.asset_id>after_asset) ORDER BY s.asset_id,s.revision DESC),
 page AS (SELECT * FROM latest WHERE kind='store' ORDER BY asset_id LIMIT limit_value+1)
 SELECT coalesce(jsonb_agg(jsonb_build_object('asset_id',asset_id,'name',frozen_condition#>>'{data,name}','category',frozen_condition#>>'{data,category}','condition',frozen_condition#>>'{data,condition}','stored_tick',tick::text) ORDER BY asset_id) FILTER(WHERE rn<=limit_value),'[]'),max(asset_id::text) FILTER(WHERE rn<=limit_value)::uuid,count(*)>limit_value
 INTO items,last_id,more FROM (SELECT page.*,row_number() OVER(ORDER BY asset_id) rn FROM page) x;
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'items',items,'next_cursor',CASE WHEN more THEN last_id ELSE NULL END);
END $$;
ALTER TABLE tycoon.inventory_step ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.inventory_step FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.inventory_move','tycoon','tycoon.inventory_move(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
