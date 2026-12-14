-- Phase 9E: persistent mission checks, offers, choices and settlement.
CREATE TABLE tycoon.mission_check(
 source_id uuid PRIMARY KEY REFERENCES rpg.events(id),trigger_key text NOT NULL UNIQUE,
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 probability integer NOT NULL CHECK(probability IN (40,50,60)),draw_id uuid NOT NULL UNIQUE REFERENCES rpg.draws(id),
 issued boolean NOT NULL,offer_id uuid NOT NULL UNIQUE
);
CREATE INDEX mission_check_time ON tycoon.mission_check(tick) WHERE issued;
CREATE TABLE tycoon.mission_offer(
 offer_id uuid PRIMARY KEY,source_kind text NOT NULL CHECK(source_kind IN ('daily','event')),
 fact_id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 revision bigint NOT NULL,tick bigint NOT NULL,objective_key text NOT NULL UNIQUE,
 candidates jsonb NOT NULL,chosen jsonb NOT NULL,draw_id uuid NOT NULL UNIQUE REFERENCES rpg.draws(id),reward jsonb NOT NULL
);
CREATE TABLE tycoon.mission_resolution(
 offer_id uuid PRIMARY KEY REFERENCES tycoon.mission_offer(offer_id),fact_id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 outcome text NOT NULL CHECK(outcome IN ('complete','decline')),result_id uuid UNIQUE REFERENCES rpg.events(id),
 evidence jsonb NOT NULL
);
CREATE FUNCTION tycoon.mission_probability(v jsonb) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE tags text[];
BEGIN
 PERFORM rpg.keys(v,ARRAY['trigger_key','qualifiers','basis'],ARRAY['trigger_key','qualifiers','basis']);
 PERFORM rpg.nonempty(v->>'trigger_key');PERFORM rpg.nonempty(v->>'basis');
 tags:=rpg.text_array(v->'qualifiers');
 PERFORM rpg.require(cardinality(tags)>0 AND ARRAY['opportunity','accomplishment','discovery']@>tags,'invalid actual mission trigger');
 RETURN CASE WHEN 'discovery'=ANY(tags) THEN 60 WHEN 'accomplishment'=ANY(tags) THEN 50 ELSE 40 END;
END $$;
CREATE FUNCTION tycoon.mission_trigger(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; prob integer; roll jsonb; issued_value boolean; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; t bigint:=rpg.uint(ctx->'tick'); offer_ref uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.mission_trigger');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.mission_trigger_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.origin),'System origin required');
 prob:=tycoon.mission_probability(f.data);offer_ref:=tycoon.id_for(f.id,'mission');
 roll:=tycoon.day_draw(ctx,f.id,'tycoon.mission',1000000000);
 issued_value:=(roll->>'result')::bigint<prob*10000000;
 INSERT INTO tycoon.mission_check VALUES(f.id,f.data->>'trigger_key',op,rev,t,prob,(roll->>'id')::uuid,issued_value,offer_ref);
 RETURN jsonb_build_object('status','checked','mission_pending',issued_value);
END $$;
CREATE FUNCTION tycoon.mission_source(offer_ref uuid) RETURNS TABLE(kind text,tick bigint) LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT 'daily',d.tick FROM tycoon.offers o JOIN tycoon.day_receipt d ON d.id=o.day_id WHERE o.id=offer_ref AND o.kind='mission'
 UNION ALL SELECT 'event',m.tick FROM tycoon.mission_check m WHERE m.offer_id=offer_ref AND m.issued
$$;
CREATE FUNCTION tycoon.mission_reward(template text,significance text) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE n integer; cls text:='standard';
BEGIN
 n:=CASE template
 WHEN 'M01' THEN CASE significance WHEN 'minor' THEN 2 WHEN 'moderate' THEN 4 WHEN 'major' THEN 8 END
 WHEN 'M02' THEN CASE significance WHEN 'moderate' THEN 5 WHEN 'major' THEN 9 WHEN 'extraordinary' THEN 2 WHEN 'historic' THEN 4 END
 WHEN 'M03' THEN CASE significance WHEN 'minor' THEN 1 WHEN 'moderate' THEN 3 WHEN 'major' THEN 6 END
 WHEN 'M04' THEN CASE significance WHEN 'moderate' THEN 6 WHEN 'major' THEN 9 WHEN 'extraordinary' THEN 3 END
 WHEN 'M05' THEN CASE significance WHEN 'moderate' THEN 3 END END;
 PERFORM rpg.require(n IS NOT NULL,'unapproved mission template/scale');
 IF significance='historic' THEN RETURN '["supreme","premium","premium","premium"]'; END IF;
 IF significance='extraordinary' THEN cls:='premium'; END IF;
 RETURN (SELECT jsonb_agg(cls) FROM generate_series(1,n));
END $$;
CREATE FUNCTION tycoon.mission_candidates(v jsonb,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE item jsonb; k text; out_items jsonb:='[]'; contextual jsonb; keys text[]:='{}'; deadline bigint;
BEGIN
 PERFORM rpg.keys(v,ARRAY['offer_id','candidates','basis'],ARRAY['offer_id','candidates','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require(jsonb_typeof(v->'candidates')='array' AND jsonb_array_length(v->'candidates') BETWEEN 1 AND 100,'bounded actual mission candidates required');
 FOR item IN SELECT value FROM jsonb_array_elements(v->'candidates') LOOP
  PERFORM rpg.keys(item,ARRAY['objective_key','template','significance','objective','criterion','deadline','basis'],ARRAY['objective_key','template','significance','objective','criterion','deadline','basis']);
  k:=item->>'objective_key';PERFORM rpg.nonempty(k);PERFORM rpg.nonempty(item->>'objective');PERFORM rpg.nonempty(item->>'criterion');PERFORM rpg.nonempty(item->>'basis');
  PERFORM rpg.require(NOT k=ANY(keys),'duplicate mission objective in choice set');keys:=array_append(keys,k);
  PERFORM tycoon.mission_reward(item->>'template',item->>'significance');
  IF item->>'deadline'<>'' THEN
   deadline:=rpg.uint(item->'deadline');PERFORM rpg.require(deadline>t AND item->>'template'<>'M05','invalid disclosed actual deadline');
  END IF;
  IF NOT EXISTS(SELECT 1 FROM tycoon.mission_offer m WHERE m.objective_key=k AND m.revision<rev) THEN out_items:=out_items||jsonb_build_array(item); END IF;
 END LOOP;
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'objective_key'),'[]') INTO contextual FROM jsonb_array_elements(out_items) x WHERE x->>'template'<>'M05';
 IF jsonb_array_length(contextual)>0 THEN RETURN contextual; END IF;
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'objective_key'),'[]') INTO out_items FROM jsonb_array_elements(out_items) x;
 PERFORM rpg.require(jsonb_array_length(out_items)>0,'successful offer retained; supply a distinct grounded fallback objective');
 RETURN out_items;
END $$;
CREATE FUNCTION tycoon.mission_materialize(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick'); ref uuid; src record; options jsonb; chosen_item jsonb; roll jsonb; terms jsonb;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.mission_materialize');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.mission_candidates_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 ref:=(f.data->>'offer_id')::uuid;SELECT * INTO STRICT src FROM tycoon.mission_source(ref);
 PERFORM rpg.require(src.tick<=t AND NOT EXISTS(SELECT 1 FROM tycoon.mission_offer WHERE offer_id=ref),'actual pending mission entitlement required');
 options:=tycoon.mission_candidates(f.data,rev,t);
 roll:=tycoon.day_draw(ctx,ref,'tycoon.mission_choice',jsonb_array_length(options));chosen_item:=options->((roll->>'result')::integer);
 terms:=tycoon.mission_reward(chosen_item->>'template',chosen_item->>'significance');
 INSERT INTO tycoon.mission_offer VALUES(ref,src.kind,f.id,op,rev,t,chosen_item->>'objective_key',options,chosen_item,(roll->>'id')::uuid,terms);
 RETURN jsonb_build_object('status','offered','offer_id',ref);
END $$;
CREATE FUNCTION tycoon.mission_result(v jsonb,m tycoon.mission_offer,t bigint,rev bigint,p uuid) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE result_ref uuid; f rpg.events%ROWTYPE;
BEGIN
 PERFORM rpg.keys(v,ARRAY['offer_id','outcome','result_id','basis'],ARRAY['offer_id','outcome','result_id','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require((v->>'offer_id')::uuid=m.offer_id AND t>=m.tick AND m.revision<rev AND v->>'outcome' IN ('complete','decline'),'invalid offered mission resolution');
 IF v->>'outcome'='decline' THEN PERFORM rpg.require(v->>'result_id'='','decline cannot consume outcome');RETURN NULL; END IF;
 result_ref:=(v->>'result_id')::uuid;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=result_ref AND type='tycoon.mission_result_fact' AND visibility='private' AND tick>=m.tick AND tick<=t AND revision<=rev;
 PERFORM rpg.keys(f.data,ARRAY['principal','objective_key','criterion','actual_outcome','basis'],ARRAY['principal','objective_key','criterion','actual_outcome','basis']);
 PERFORM rpg.nonempty(f.data->>'actual_outcome');PERFORM rpg.nonempty(f.data->>'basis');
 PERFORM rpg.require(f.data->>'principal'=p::text AND f.data->>'objective_key'=m.objective_key AND f.data->>'criterion'=m.chosen->>'criterion' AND (m.chosen->>'deadline'='' OR f.tick<=rpg.uint(m.chosen->'deadline')),'actual matching completed outcome required');
 RETURN result_ref;
END $$;
CREATE FUNCTION tycoon.mission_settle(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;m tycoon.mission_offer%ROWTYPE;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');p uuid; result_ref uuid; idx integer;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.mission_settle');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.origin;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.mission_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 SELECT * INTO STRICT m FROM tycoon.mission_offer WHERE offer_id=(f.data->>'offer_id')::uuid;
 result_ref:=tycoon.mission_result(f.data,m,t,rev,p);
 INSERT INTO tycoon.mission_resolution VALUES(m.offer_id,f.id,op,rev,t,f.data->>'outcome',result_ref,f.data);
 IF result_ref IS NOT NULL THEN
  FOR idx IN 1..jsonb_array_length(m.reward) LOOP PERFORM tycoon.issue(ctx,p,'mission',m.offer_id,idx,m.reward->>(idx-1)); END LOOP;
 END IF;
 RETURN jsonb_build_object('status',f.data->>'outcome','offer_id',m.offer_id);
END $$;
CREATE FUNCTION tycoon.mission_gap(last_day bigint,t bigint,rev bigint) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN EXISTS(SELECT 1 FROM tycoon.mission_check m WHERE m.issued AND m.revision<rev AND m.tick>=coalesce((SELECT d.tick FROM tycoon.day_receipt d WHERE d.day_index=last_day),0) AND m.tick<t)
 THEN 1 ELSE coalesce((SELECT d.days_since_issue FROM tycoon.day_receipt d WHERE d.day_index=last_day),0)+1 END
$$;
CREATE FUNCTION tycoon.mission_credit_count(op uuid) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT count(*)::integer FROM tycoon.entitlement WHERE operation_id=op AND source_kind='mission'
$$;
CREATE FUNCTION tycoon.mission_draw_link(op uuid,draw_ref uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.mission_check WHERE operation_id=op AND draw_id=draw_ref) OR EXISTS(SELECT 1 FROM tycoon.mission_offer WHERE operation_id=op AND draw_id=draw_ref)
$$;
CREATE FUNCTION tycoon.mission_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;c tycoon.mission_check%ROWTYPE;m tycoon.mission_offer%ROWTYPE;s tycoon.mission_resolution%ROWTYPE; f rpg.events%ROWTYPE; r rpg.draws%ROWTYPE; src record; opts jsonb; selected jsonb; expected integer:=0; idx integer; req jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.origin;
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 PERFORM rpg.require(NOT(EXISTS(SELECT 1 FROM tycoon.mission_check WHERE operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.day_receipt WHERE operation_id=op)),'separate daily boundary and event mission checks');
 FOR c IN SELECT * FROM tycoon.mission_check WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=c.source_id AND type='tycoon.mission_trigger_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=c.tick;
  r:=tycoon.read_draw(op,c.source_id,'tycoon.mission',1000000000,c.draw_id);
  PERFORM rpg.require(c.revision=rev AND c.trigger_key=f.data->>'trigger_key' AND c.probability=tycoon.mission_probability(f.data) AND c.issued=(r.result<c.probability*10000000) AND c.offer_id=tycoon.id_for(c.source_id,'mission'),'mission trigger verification mismatch');
 END LOOP;
 FOR m IN SELECT * FROM tycoon.mission_offer WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=m.fact_id AND type='tycoon.mission_candidates_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=m.tick;
  SELECT * INTO STRICT src FROM tycoon.mission_source(m.offer_id);
  opts:=tycoon.mission_candidates(f.data,rev,m.tick);r:=tycoon.read_draw(op,m.offer_id,'tycoon.mission_choice',jsonb_array_length(opts),m.draw_id);selected:=opts->r.result::integer;
  PERFORM rpg.require(m.revision=rev AND m.offer_id::text=f.data->>'offer_id' AND src.kind=m.source_kind AND src.tick<=m.tick AND m.candidates=opts AND m.chosen=selected AND m.objective_key=selected->>'objective_key' AND m.reward=tycoon.mission_reward(selected->>'template',selected->>'significance'),'mission offer verification mismatch');
 END LOOP;
 FOR s IN SELECT * FROM tycoon.mission_resolution WHERE operation_id=op LOOP
  SELECT * INTO STRICT m FROM tycoon.mission_offer WHERE offer_id=s.offer_id;
  SELECT * INTO STRICT f FROM rpg.events WHERE id=s.fact_id AND type='tycoon.mission_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=s.tick;
  PERFORM rpg.require(s.revision=rev AND s.evidence=f.data AND s.outcome=f.data->>'outcome' AND s.result_id IS NOT DISTINCT FROM tycoon.mission_result(f.data,m,s.tick,rev,p),'mission resolution verification mismatch');
  IF s.outcome='complete' THEN
   FOR idx IN 1..jsonb_array_length(m.reward) LOOP PERFORM tycoon.check_credit(op,p,'mission',s.offer_id,idx,m.reward->>(idx-1),s.tick);expected:=expected+1; END LOOP;
  END IF;
 END LOOP;
 PERFORM rpg.require(expected=tycoon.mission_credit_count(op),'unaccounted mission credits');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.mission_check WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.mission_trigger') AND (SELECT count(*) FROM tycoon.mission_offer WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.mission_materialize') AND (SELECT count(*) FROM tycoon.mission_resolution WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.mission_settle'),'mission action coverage');
 RETURN jsonb_build_object('status','ok','checks',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.source_id),'[]') FROM tycoon.mission_check x WHERE operation_id=op)),'offers',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.offer_id),'[]') FROM tycoon.mission_offer x WHERE operation_id=op)),'resolution',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.offer_id),'[]') FROM tycoon.mission_resolution x WHERE operation_id=op)));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['mission_check','mission_offer','mission_resolution'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES ('tycoon.mission_trigger','tycoon','tycoon.mission_trigger(jsonb,jsonb)'),('tycoon.mission_materialize','tycoon','tycoon.mission_materialize(jsonb,jsonb)'),('tycoon.mission_settle','tycoon','tycoon.mission_settle(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
