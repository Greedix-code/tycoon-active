-- Phase 9K: immutable actual comprehension and consumable stock tied to genuine delivery.
CREATE TABLE tycoon.method_comprehension(
 delivery_id uuid PRIMARY KEY REFERENCES tycoon.reward_delivery(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 method_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),entry_id text NOT NULL,activation_id uuid UNIQUE REFERENCES tycoon.reward_activation(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 catalog_effect text NOT NULL,terms jsonb
);
CREATE INDEX method_comprehension_op ON tycoon.method_comprehension(operation_id);
CREATE FUNCTION tycoon.reward_method_terms(entry text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE m jsonb:=tycoon.adapter_for(entry)->'method';n integer;lo integer;hi integer;
BEGIN
 PERFORM rpg.require(tycoon.adapter_for(entry)->>'adapter'='method_entitlement','actual method reward required');
 n:=split_part(entry,'-',2)::integer;
 -- Higher-order qualitative methods retain their exact catalog scope; ordinary numerical work uses baseline terms, not invented multipliers.
 IF m IS NULL THEN RETURN tycoon.method_terms('{"efficiency":"1","capacity":"1","recovery":"1","purification":"1","passive_fraction":"0","min_realm":"1","max_realm":"0","basis":"system qualitative method; actual compatible scope governed by catalog"}'::jsonb);END IF;
 lo:=CASE n WHEN 2 THEN 2 WHEN 3 THEN 3 ELSE 1 END;
 hi:=CASE n WHEN 1 THEN 1 WHEN 2 THEN 2 WHEN 3 THEN 4 WHEN 4 THEN 10 WHEN 5 THEN 13 END;
 PERFORM rpg.require(hi IS NOT NULL,'unknown numerical method scope');
 -- Unspecified quantitative terms use ordinary baseline; passive practice conservative quarter rate.
 RETURN tycoon.method_terms(jsonb_build_object('efficiency',coalesce(m->>'efficiency','1'),'capacity',coalesce(m->>'capacity','1'),'recovery','1','purification',coalesce(m->>'purification','1'),'passive_fraction',CASE WHEN m->'passive'='true'::jsonb THEN '0.25' ELSE '0' END,'min_realm',lo::text,'max_realm',hi::text,'basis','system.reward:'||entry));
END $$;
CREATE FUNCTION tycoon.comprehend_reward(ctx jsonb,delivery_ref uuid,activation_ref uuid DEFAULT NULL) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE;f rpg.events%ROWTYPE;recipient uuid;method_ref uuid;m jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery_ref;
 IF tycoon.adapter_for(d.entry_id)->>'adapter'<>'method_entitlement' THEN RETURN;END IF;
 IF activation_ref IS NULL AND right(d.entry_id,2)<>'-A' THEN RETURN;END IF;
 PERFORM rpg.require((activation_ref IS NULL AND d.operation_id=op AND right(d.entry_id,2)='-A') OR (activation_ref IS NOT NULL AND right(d.entry_id,2)='-B' AND EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.id=activation_ref AND a.delivery_id=d.id AND a.operation_id=op AND a.mode='voluntary')),'actual direct comprehension or voluntary archive use required');
 recipient:=d.principal;method_ref:=d.actual_record;
 IF activation_ref IS NOT NULL THEN
  SELECT e.* INTO STRICT f FROM rpg.events e JOIN tycoon.reward_activation a ON a.fact_id=e.id WHERE a.id=activation_ref;
  recipient:=tycoon.reward_recipient(d,f.data);
  IF recipient<>d.principal THEN method_ref:=tycoon.reward_outcome(d,f);END IF;
 END IF;
 m:=tycoon.reward_method_terms(d.entry_id);
 INSERT INTO tycoon.method_comprehension VALUES(d.id,recipient,method_ref,d.entry_id,activation_ref,op,rev,t,tycoon.catalog_entry(d.entry_id)->>'effect',m);
 IF recipient=d.principal AND m IS NOT NULL THEN INSERT INTO tycoon.cultivation_method VALUES(method_ref,recipient,m,op,rev);END IF;
END $$;
CREATE FUNCTION tycoon.portion_count(entry text) RETURNS integer LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE entry WHEN 'R5-1-A' THEN 3 WHEN 'R5-2-A' THEN 5 WHEN 'R5-3-A' THEN 3 ELSE 1 END
$$;
CREATE FUNCTION tycoon.material_quantitative(entry text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$ SELECT entry IN ('R5-2-A','R5-2-B','R5-3-A','R5-3-B','R5-4-A','R5-4-B','R5-7-A','R5-7-B') $$;
CREATE TABLE tycoon.material_stock(
 delivery_id uuid PRIMARY KEY REFERENCES tycoon.reward_delivery(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 entry_id text NOT NULL,portions integer NOT NULL CHECK(portions>0),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL
);
CREATE INDEX material_stock_op ON tycoon.material_stock(operation_id);
CREATE FUNCTION tycoon.material_receive(ctx jsonb,delivery_ref uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE;
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery_ref;
 IF tycoon.catalog_entry(d.entry_id)->>'family'<>'material' THEN RETURN;END IF;
 INSERT INTO tycoon.material_stock VALUES(d.id,d.principal,d.entry_id,tycoon.portion_count(d.entry_id),d.operation_id,d.revision,d.tick);
END $$;
CREATE FUNCTION tycoon.material_remaining(delivery_ref uuid,rev bigint) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT s.portions-(SELECT count(*)::integer FROM tycoon.reward_activation a WHERE a.delivery_id=s.delivery_id AND a.revision<=rev) FROM tycoon.material_stock s WHERE s.delivery_id=delivery_ref AND s.revision<=rev
$$;
CREATE FUNCTION tycoon.comprehension_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;c tycoon.method_comprehension%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;s tycoon.material_stock%ROWTYPE;f rpg.events%ROWTYPE;recipient uuid;method_ref uuid;m jsonb;
BEGIN
 FOR c IN SELECT * FROM tycoon.method_comprehension WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=c.delivery_id;
  recipient:=d.principal;method_ref:=d.actual_record;
  IF c.activation_id IS NOT NULL THEN
   SELECT e.* INTO STRICT f FROM rpg.events e JOIN tycoon.reward_activation a ON a.fact_id=e.id WHERE a.id=c.activation_id;
   recipient:=tycoon.reward_recipient(d,f.data);
   IF recipient<>d.principal THEN method_ref:=tycoon.reward_outcome(d,f);END IF;
  END IF;
  m:=tycoon.reward_method_terms(d.entry_id);
  PERFORM rpg.require(c.principal=recipient AND c.method_id=method_ref AND c.entry_id=d.entry_id AND c.revision=rev AND c.catalog_effect=tycoon.catalog_entry(d.entry_id)->>'effect' AND c.terms IS NOT DISTINCT FROM m AND ((right(d.entry_id,2)='-A' AND c.activation_id IS NULL AND d.operation_id=op AND c.tick=d.tick) OR (right(d.entry_id,2)='-B' AND EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.id=c.activation_id AND a.delivery_id=d.id AND a.operation_id=op AND a.tick=c.tick))) AND (recipient<>d.principal OR m IS NULL OR EXISTS(SELECT 1 FROM tycoon.cultivation_method cm WHERE cm.id=c.method_id AND cm.principal=c.principal AND cm.terms=m AND cm.operation_id=op)),'exact method comprehension evidence');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd WHERE rd.operation_id=op AND tycoon.adapter_for(rd.entry_id)->>'adapter'='method_entitlement' AND right(rd.entry_id,2)='-A' AND NOT EXISTS(SELECT 1 FROM tycoon.method_comprehension x WHERE x.delivery_id=rd.id AND x.operation_id=op)) AND NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.operation_id=op AND tycoon.adapter_for(a.entry_id)->>'adapter'='method_entitlement' AND NOT EXISTS(SELECT 1 FROM tycoon.method_comprehension x WHERE x.activation_id=a.id AND x.operation_id=op)),'method comprehension coverage');
 FOR s IN SELECT * FROM tycoon.material_stock WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=s.delivery_id AND operation_id=op;
  PERFORM rpg.require(s.principal=d.principal AND s.entry_id=d.entry_id AND s.portions=tycoon.portion_count(d.entry_id) AND s.revision=rev AND s.tick=d.tick AND tycoon.catalog_entry(d.entry_id)->>'family'='material','exact material stock delivery');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd WHERE rd.operation_id=op AND tycoon.catalog_entry(rd.entry_id)->>'family'='material' AND NOT EXISTS(SELECT 1 FROM tycoon.material_stock st WHERE st.delivery_id=rd.id AND st.operation_id=op)),'material stock coverage');
 RETURN jsonb_build_object('status','ok','comprehension',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.delivery_id),'[]') FROM tycoon.method_comprehension x WHERE operation_id=op)),'materials',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.delivery_id),'[]') FROM tycoon.material_stock x WHERE operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_materials(i uuid,rev bigint,epoch bigint,cfg text,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;items jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.authority;
 PERFORM rpg.require(ids IS NOT NULL AND cardinality(ids)<=200 AND array_position(ids,NULL) IS NULL,'invalid exact material selection');
 SELECT coalesce(jsonb_agg(jsonb_build_object('delivery_id',s.delivery_id,'name',tycoon.catalog_entry(s.entry_id)->>'name','portions_remaining',tycoon.material_remaining(s.delivery_id,rev)) ORDER BY s.delivery_id),'[]') INTO items FROM tycoon.material_stock s WHERE s.principal=p AND s.delivery_id=ANY(ids) AND s.revision<=rev;
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'materials',items);
END $$;
DO $$ DECLARE t text;BEGIN
 FOREACH t IN ARRAY ARRAY['method_comprehension','material_stock'] LOOP
 EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
CREATE FUNCTION tycoon.read_methods(i uuid,rev bigint,epoch bigint,cfg text,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;items jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.authority;
 PERFORM rpg.require(ids IS NOT NULL AND cardinality(ids)<=200 AND array_position(ids,NULL) IS NULL,'invalid exact method selection');
 SELECT coalesce(jsonb_agg(jsonb_build_object('method_id',c.method_id,'name',tycoon.catalog_entry(c.entry_id)->>'name','known_effect',c.catalog_effect,'practice_terms',CASE WHEN c.terms IS NULL THEN NULL ELSE c.terms-'basis' END,'practice_status',CASE WHEN split_part(c.entry_id,'-',2)::integer>=6 THEN 'registered_with_qualitative_scope' ELSE 'registered' END) ORDER BY c.method_id),'[]') INTO items FROM tycoon.method_comprehension c WHERE c.principal=p AND c.method_id=ANY(ids) AND c.revision<=rev;
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'methods',items);
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
