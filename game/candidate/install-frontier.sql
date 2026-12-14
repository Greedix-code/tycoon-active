-- Phase 9L: earned frontier operations, distinct persistent results and actual physical projection.
CREATE TABLE tycoon.frontier_use(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 kind text NOT NULL CHECK(kind IN('inspect','design','domain','instrument','route')),
 stage integer NOT NULL,frontier integer NOT NULL CHECK(frontier>=1),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 output_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),movement_id uuid UNIQUE REFERENCES tycoon.inventory_step(id),
 evidence jsonb NOT NULL,snapshots jsonb NOT NULL
);
CREATE INDEX frontier_op ON tycoon.frontier_use(operation_id);
CREATE FUNCTION tycoon.frontier_limit(kind_value text,stage_value integer) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE first_stage integer;
BEGIN
 first_stage:=CASE kind_value WHEN 'inspect' THEN 7 WHEN 'design' THEN 8 WHEN 'domain' THEN 9 WHEN 'instrument' THEN 10 WHEN 'route' THEN 11 END;
 PERFORM rpg.require(first_stage IS NOT NULL AND stage_value>=first_stage,'frontier operation not yet earned');
 RETURN (stage_value-first_stage)/5+1;
END $$;
CREATE FUNCTION tycoon.frontier_terms(v jsonb,fid uuid,p uuid,rev bigint,t bigint,op uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE kind_value text:=v->>'kind';stage_value integer:=tycoon.capability_stage(rev);lim integer;
 anchors uuid[];laws uuid[];inputs uuid[];domains uuid[]:='{}';x uuid;rr rpg.records%ROWTYPE;maprow rpg.records%ROWTYPE;outrow rpg.records%ROWTYPE;w rpg.records%ROWTYPE;
 m tycoon.inventory_step%ROWTYPE;prior_use tycoon.frontier_use%ROWTYPE;workspace_ref uuid;map_ref uuid;movement_ref uuid;snaps jsonb:='[]';design_count integer:=0;knowledge_count integer:=0;anchor_base integer;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','kind','anchors','laws','inputs','map_id','workspace_id','movement_id','output_id','consent','safe','authorized','basis'],ARRAY['principal','kind','anchors','laws','inputs','map_id','workspace_id','movement_id','output_id','consent','safe','authorized','basis']);
 PERFORM rpg.nonempty(v->>'basis');lim:=tycoon.frontier_limit(kind_value,stage_value);
 PERFORM rpg.require(v->>'principal'=p::text AND v->'consent'='true'::jsonb AND v->'safe'='true'::jsonb AND v->'authorized'='true'::jsonb,'voluntary actual safe authorized frontier use required');
 SELECT coalesce(array_agg(j.value::uuid ORDER BY j.value),'{}') INTO anchors FROM jsonb_array_elements_text(v->'anchors') j(value);
 SELECT coalesce(array_agg(j.value::uuid ORDER BY j.value),'{}') INTO laws FROM jsonb_array_elements_text(v->'laws') j(value);
 SELECT coalesce(array_agg(j.value::uuid ORDER BY j.value),'{}') INTO inputs FROM jsonb_array_elements_text(v->'inputs') j(value);
 PERFORM rpg.require(cardinality(anchors)=(SELECT count(DISTINCT j.value) FROM unnest(anchors) j(value)) AND cardinality(laws)=(SELECT count(DISTINCT j.value) FROM unnest(laws) j(value)) AND cardinality(inputs)=(SELECT count(DISTINCT j.value) FROM unnest(inputs) j(value)),'distinct actual scope identities required');
 anchor_base:=CASE WHEN kind_value='route' THEN 2 ELSE 1 END;
 PERFORM rpg.require(cardinality(anchors)>=anchor_base AND cardinality(inputs)>=1,'actual known anchor and supplied inputs required');
 map_ref:=(v->>'map_id')::uuid;
 SELECT * INTO STRICT maprow FROM rpg.records WHERE id=map_ref AND type='tycoon.anchor_map' AND entity_id=p AND NOT archived AND revision<rev;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use u WHERE u.output_id=map_ref AND u.kind='anchor_map' AND u.output_snapshot=to_jsonb(maprow) AND u.revision<rev) AND NOT EXISTS(SELECT 1 FROM unnest(anchors) a WHERE NOT(maprow.data->'anchors'?a::text) OR NOT EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=a AND e.type='tycoon.world_site' AND NOT e.archived)),'actual mapped known anchors required');
 snaps:=jsonb_build_array(to_jsonb(maprow));
 FOR x IN SELECT unnest(inputs) LOOP
  SELECT * INTO STRICT rr FROM rpg.records WHERE id=x AND entity_id=p AND NOT archived AND revision<rev;
  IF rr.type='tycoon.knowledge' THEN
   PERFORM rpg.require(rpg.uint(rr.data->'disclosed_tick')<=t,'actual acquired evidence required');knowledge_count:=knowledge_count+1;
   PERFORM rpg.nonempty(rr.data->>'claim');PERFORM rpg.nonempty(rr.data->>'source');
  ELSIF rr.type='tycoon.frontier_result' THEN
   SELECT * INTO STRICT prior_use FROM tycoon.frontier_use WHERE output_id=x AND principal=p AND revision<rev;
   PERFORM rpg.require(prior_use.snapshots->'output'=to_jsonb(rr),'actual prior frontier result required');
   IF prior_use.kind='design' THEN design_count:=design_count+1;END IF;
   IF prior_use.kind='domain' THEN domains:=array_append(domains,x);END IF;
  ELSE RAISE EXCEPTION 'unsupported frontier source' USING ERRCODE='22023';END IF;
  snaps:=snaps||jsonb_build_array(to_jsonb(rr));
 END LOOP;
 FOR x IN SELECT unnest(laws) LOOP
  PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=x AND e.type='tycoon.law_family' AND NOT e.archived) AND EXISTS(SELECT 1 FROM rpg.records r WHERE r.id=ANY(inputs) AND r.type='tycoon.knowledge' AND r.data->>'subject_id'=x::text),'independently established understood law source required');
 END LOOP;
 PERFORM rpg.require(greatest(0,cardinality(anchors)-anchor_base)+greatest(0,cardinality(laws)-1)+greatest(0,cardinality(domains)-1)<=lim-1,'composition exceeds actually earned frontier');
 workspace_ref:=nullif(v->>'workspace_id','')::uuid;movement_ref:=nullif(v->>'movement_id','')::uuid;
 IF kind_value IN('design','domain') THEN
  SELECT * INTO STRICT w FROM rpg.records WHERE id=workspace_ref AND type='tycoon.research_workspace' AND entity_id=p AND revision<rev AND NOT archived;
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.capability_use u WHERE u.output_id=w.id AND u.kind='workspace_create' AND u.output_snapshot=to_jsonb(w)),'actual independent nonliving verification environment required');
  snaps:=snaps||jsonb_build_array(to_jsonb(w));
 ELSE PERFORM rpg.require(workspace_ref IS NULL,'unrelated workspace');END IF;
 IF kind_value='inspect' THEN PERFORM rpg.require(knowledge_count>=1,'supplied evidence for causal reconstruction required');
 ELSIF kind_value='design' THEN PERFORM rpg.require(cardinality(inputs)>=2 AND cardinality(laws)>=1,'actual sources and understood laws for executable design required');
 ELSIF kind_value='domain' THEN PERFORM rpg.require(design_count>=1 AND cardinality(laws)>=1,'verified compatible design and understood laws required for test domain');
 ELSIF kind_value='instrument' THEN
  SELECT * INTO STRICT m FROM tycoon.inventory_step WHERE id=movement_ref AND principal=p AND operation_id=op AND revision=rev AND tick=t AND kind='anchor_project';
  PERFORM rpg.require(m.destination=ANY(anchors) AND m.evidence->>'map_id'=map_ref::text AND m.evidence->>'frontier_fact'=fid::text,'actual stored instrument placement through an authorized known anchor required');
  snaps:=snaps||jsonb_build_array(to_jsonb(m));
 ELSIF kind_value='route' THEN PERFORM rpg.require(knowledge_count>=1,'actual reversible route evidence required');END IF;
 PERFORM rpg.require((kind_value='instrument')=(movement_ref IS NOT NULL),'movement only for instrument operation');
 SELECT * INTO STRICT outrow FROM rpg.records WHERE id=(v->>'output_id')::uuid AND entity_id=p AND type='tycoon.frontier_result' AND visibility='private' AND revision=rev AND NOT archived;
 PERFORM rpg.require(outrow.data->>'source'='system.frontier:'||fid::text AND outrow.data->>'kind'=kind_value AND outrow.data->'anchors'=v->'anchors' AND outrow.data->'laws'=v->'laws' AND outrow.data->'nonliving_only'='true'::jsonb AND outrow.data->'verified'='true'::jsonb AND outrow.data->'travel_authorized'='false'::jsonb AND (kind_value<>'route' OR outrow.data->'reversible'='true'::jsonb),'actual verified scoped result; no living subjects or implied travel');
 PERFORM rpg.nonempty(outrow.data->>'result');PERFORM rpg.nonempty(outrow.data->>'limitations');
 RETURN jsonb_build_object('stage',stage_value,'frontier',lim,'inputs',snaps,'output',to_jsonb(outrow));
END $$;
CREATE FUNCTION tycoon.use_frontier(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;q jsonb;v jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.use_frontier');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.frontier_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.frontier_terms(v,f.id,p,rev,t,op);
 INSERT INTO tycoon.frontier_use VALUES(f.id,p,v->>'kind',(q->>'stage')::integer,(q->>'frontier')::integer,op,rev,t,(v->>'output_id')::uuid,nullif(v->>'movement_id','')::uuid,v,q);
 RETURN jsonb_build_object('status','executed','output_id',v->>'output_id');
END $$;
CREATE FUNCTION tycoon.frontier_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;u tycoon.frontier_use%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR u IN SELECT * FROM tycoon.frontier_use WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=u.id AND type='tycoon.frontier_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=u.tick;
  q:=tycoon.frontier_terms(f.data,f.id,p,rev,u.tick,op);
  PERFORM rpg.require(u.revision=rev AND u.principal=p AND u.kind=f.data->>'kind' AND u.stage=(q->>'stage')::integer AND u.frontier=(q->>'frontier')::integer AND u.output_id::text=f.data->>'output_id' AND u.movement_id IS NOT DISTINCT FROM nullif(f.data->>'movement_id','')::uuid AND u.evidence=f.data AND u.snapshots=q,'frontier receipt mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.frontier_use WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.use_frontier') AND NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.type='tycoon.frontier_result' AND r.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.frontier_use x WHERE x.output_id=r.id AND x.operation_id=op AND x.snapshots->'output'=to_jsonb(r))) AND NOT EXISTS(SELECT 1 FROM tycoon.inventory_step m WHERE m.operation_id=op AND m.kind='anchor_project' AND NOT EXISTS(SELECT 1 FROM tycoon.frontier_use x WHERE x.movement_id=m.id AND x.operation_id=op)),'frontier output and physical movement coverage');
 RETURN jsonb_build_object('status','ok','frontier',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.frontier_use x WHERE x.operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_frontier(i uuid,rev bigint,epoch bigint,cfg text,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;items jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.authority;
 PERFORM rpg.require(ids IS NOT NULL AND cardinality(ids)<=200 AND array_position(ids,NULL) IS NULL,'exact result selection required');
 SELECT coalesce(jsonb_agg(jsonb_build_object('output_id',u.output_id,'kind',u.kind,'result',(u.snapshots#>'{output,data}')-'source') ORDER BY u.revision,u.id),'[]') INTO items FROM tycoon.frontier_use u WHERE u.principal=p AND u.output_id=ANY(ids);
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'results',items);
END $$;
ALTER TABLE tycoon.frontier_use ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.frontier_use FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.use_frontier','tycoon','tycoon.use_frontier(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;

-- Known-state monitoring. Derived on demand from exact current context; no wall clock, new RNG or fictional advancement.
CREATE FUNCTION tycoon.read_monitor(i uuid,rev bigint,epoch bigint,cfg text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;o tycoon.origin%ROWTYPE;stage_value integer;ap numeric;next_terms jsonb;
 credits jsonb;undelivered bigint;work_pending bigint;projection jsonb;stats jsonb;portfolio_state text;day_done bigint;calendar_day bigint;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);
 SELECT principal INTO p FROM tycoon.authority;
 IF p IS NULL OR NOT EXISTS(SELECT 1 FROM tycoon.origin) OR NOT EXISTS(SELECT 1 FROM tycoon.progress_origin) THEN RETURN jsonb_build_object('revision',f.revision::text,'status','not_initialized');END IF;
 SELECT * INTO STRICT o FROM tycoon.origin WHERE principal=p;
 stage_value:=tycoon.capability_stage(rev+1);ap:=tycoon.ap_total(rev);next_terms:=tycoon.evolution_terms(stage_value+1);
 SELECT jsonb_object_agg(cls,n) INTO credits FROM (
 SELECT c.cls,count(e.id)::bigint n FROM unnest(ARRAY['standard','premium','supreme']) c(cls)
 LEFT JOIN tycoon.entitlement e ON e.class=c.cls AND e.principal=p AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant g WHERE g.credit_id=e.id)
 GROUP BY c.cls) q;
 SELECT coalesce(sum(g.quantity-(SELECT count(*) FROM tycoon.reward_delivery d WHERE d.credit_id=g.credit_id)),0) INTO undelivered FROM tycoon.reward_grant g WHERE g.principal=p;
 SELECT count(*) INTO work_pending FROM tycoon.reward_activation a JOIN tycoon.reward_delivery d ON d.id=a.delivery_id
 WHERE d.principal=p AND EXISTS(SELECT 1 FROM tycoon.reward_effect e WHERE e.activation_id=a.id AND e.domain='work' AND e.target='cultivation' AND e.operation='add')
 AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step s WHERE s.reward_activation_id=a.id);
 projection:=tycoon.cultivation_projection(rev+1,f.tick);
 SELECT jsonb_object_agg(k,tycoon.attribute_at(k,rev+1,f.tick)::text) INTO stats FROM unnest(ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA','LUCK']) k;
 SELECT CASE WHEN pr.revision=rev THEN 'reconciled' ELSE 'historical' END INTO portfolio_state FROM tycoon.portfolio_review pr ORDER BY pr.revision DESC LIMIT 1;
 SELECT coalesce(max(day_index),0) INTO day_done FROM tycoon.day_receipt;calendar_day:=tycoon.day_index(o.anchor,f.tick);
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'status','initialized',
 'attributes',stats,'condition',tycoon.condition_at(rev+1)-'recovery_n','cultivation',jsonb_build_object('realm',projection->'realm','stage',projection->'stage','foundation',projection->'foundation','quantity',projection->'quantity','capacity',projection->'capacity','purity',projection->'purity','effective_qi',projection->'effective_qi'),
 'system',jsonb_build_object('stage',stage_value,'achievement_points',ap::text,'next_threshold',next_terms->>'threshold','credits',credits,'undelivered_portions',undelivered,'pending_work_activations',work_pending),
 'accounting',jsonb_build_object('portfolio_status',coalesce(portfolio_state,'unreconciled'),'calendar_boundary_pending',day_done<calendar_day));
END $$;
REVOKE ALL ON FUNCTION tycoon.read_monitor(uuid,bigint,bigint,text) FROM PUBLIC;
