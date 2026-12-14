-- Phase 9H: actual nonmission System event resolution, no new RNG or discarded pending successes.
CREATE TABLE tycoon.event_resolution(
 id uuid PRIMARY KEY REFERENCES tycoon.offers(id),fact_id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),
 day_id uuid NOT NULL REFERENCES tycoon.day_receipt(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 kind text NOT NULL CHECK(kind IN('discovery','resonance','service')),mode text NOT NULL CHECK(mode IN('delivered','fallback','activated')),
 actual_record uuid UNIQUE REFERENCES rpg.records(id),attribute text,amount numeric NOT NULL CHECK(amount>=0),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,snapshot jsonb NOT NULL,evidence jsonb NOT NULL,
 CHECK((mode='delivered')=(actual_record IS NOT NULL)),CHECK((mode='activated')=(attribute IS NOT NULL))
);
CREATE INDEX event_resolution_op ON tycoon.event_resolution(operation_id);
CREATE INDEX event_resolution_attribute ON tycoon.event_resolution(attribute,revision,tick);
CREATE FUNCTION tycoon.event_terms(kind_value text,attribute_index integer,mode_value text) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 IF kind_value='discovery' AND mode_value='fallback' THEN RETURN '{"credits":2,"class":"standard","amount":"0"}';END IF;
 IF kind_value='service' AND mode_value='fallback' THEN RETURN '{"credits":1,"class":"supreme","amount":"0"}';END IF;
 IF kind_value IN('discovery','service') AND mode_value='delivered' THEN RETURN '{"credits":0,"amount":"0"}';END IF;
 IF kind_value='resonance' AND mode_value='activated' AND attribute_index BETWEEN 0 AND 7 THEN
  RETURN jsonb_build_object('credits',0,'attribute',(ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA'])[attribute_index+1],'amount','10');
 END IF;
 RAISE EXCEPTION 'unsupported event fulfillment' USING ERRCODE='22023';
END $$;
CREATE FUNCTION tycoon.event_resolution_terms(v jsonb,offer_ref uuid,p uuid,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE o tycoon.offers%ROWTYPE;day_row tycoon.day_receipt%ROWTYPE;terms jsonb;r rpg.records%ROWTYPE;subject uuid;mode_value text;
BEGIN
 PERFORM rpg.keys(v,ARRAY['offer_id','mode','actual_record','consent','compatible','basis'],ARRAY['offer_id','mode','actual_record','consent','compatible','basis']);
 PERFORM rpg.nonempty(v->>'basis');PERFORM rpg.require(v->>'offer_id'=offer_ref::text,'event offer identity mismatch');
 SELECT * INTO STRICT o FROM tycoon.offers WHERE id=offer_ref AND kind IN('discovery','service','resonance');
 SELECT * INTO STRICT day_row FROM tycoon.day_receipt WHERE id=o.day_id AND tick<=t;
 mode_value:=v->>'mode';terms:=tycoon.event_terms(o.kind,day_row.attribute_index,mode_value);
 IF mode_value='delivered' THEN
  SELECT * INTO STRICT r FROM rpg.records WHERE id=(v->>'actual_record')::uuid AND type='tycoon.event_delivery' AND entity_id=p AND NOT archived AND visibility='private' AND revision=rev;
  PERFORM rpg.keys(r.data,ARRAY['offer_id','kind','source_id','description','access','basis'],ARRAY['offer_id','kind','source_id','description','access','basis']);
  subject:=(r.data->>'source_id')::uuid;
  PERFORM rpg.require(r.data->>'offer_id'=offer_ref::text AND r.data->>'kind'=o.kind AND subject<>p AND NOT tycoon.control_at(subject,p,rev) AND EXISTS(SELECT 1 FROM rpg.entities e WHERE id=subject AND NOT archived),'actual independent source and distinct fulfilled event required');
  PERFORM rpg.nonempty(r.data->>'description');PERFORM rpg.nonempty(r.data->>'access');PERFORM rpg.nonempty(r.data->>'basis');
  PERFORM rpg.require(v->'compatible'='true'::jsonb,'actual accessible compatible delivery required');
  RETURN terms||jsonb_build_object('snapshot',to_jsonb(r));
 ELSIF mode_value='fallback' THEN
  PERFORM rpg.require(v->>'actual_record'='' AND v->'compatible'='false'::jsonb,'fallback requires actual delivery infeasibility, not arbitrary substitution');
 ELSE
  PERFORM rpg.require(v->>'actual_record'='' AND v->'compatible'='true'::jsonb AND v->'consent'='true'::jsonb,'voluntary compatible resonance activation required');
 END IF;
 RETURN terms||jsonb_build_object('snapshot','{}'::jsonb);
END $$;
CREATE FUNCTION tycoon.resolve_event(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;o tycoon.offers%ROWTYPE;p uuid;terms jsonb;idx integer;v jsonb;
 op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.resolve_event');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.origin;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.event_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;SELECT * INTO STRICT o FROM tycoon.offers WHERE id=(v->>'offer_id')::uuid;
 terms:=tycoon.event_resolution_terms(v,o.id,p,rev,t);
 INSERT INTO tycoon.event_resolution VALUES(o.id,f.id,o.day_id,p,o.kind,v->>'mode',nullif(v->>'actual_record','')::uuid,terms->>'attribute',(terms->>'amount')::numeric,op,rev,t,terms->'snapshot',v);
 FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.issue(ctx,p,'event_fallback',o.id,idx,terms->>'class');END LOOP;
 RETURN jsonb_build_object('status','resolved','offer_id',o.id,'mode',v->>'mode');
END $$;
CREATE FUNCTION tycoon.resonance_bonus(attr text,rev bigint,t bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(sum(amount),0) FROM tycoon.event_resolution WHERE attribute=attr AND revision<rev AND tick<=t AND mode='activated'
$$;
CREATE FUNCTION tycoon.event_credit_count(op uuid) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT count(*)::integer FROM tycoon.entitlement WHERE operation_id=op AND source_kind='event_fallback'
$$;
CREATE FUNCTION tycoon.event_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;e tycoon.event_resolution%ROWTYPE;f rpg.events%ROWTYPE;o tycoon.offers%ROWTYPE;terms jsonb;idx integer;expected integer:=0;
BEGIN
 SELECT principal INTO p FROM tycoon.origin;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR e IN SELECT * FROM tycoon.event_resolution WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=e.fact_id AND type='tycoon.event_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=e.tick;
  SELECT * INTO STRICT o FROM tycoon.offers WHERE id=e.id;
  terms:=tycoon.event_resolution_terms(f.data,e.id,p,rev,e.tick);
  PERFORM rpg.require(e.revision=rev AND e.day_id=o.day_id AND e.kind=o.kind AND e.principal=p AND e.evidence=f.data AND e.mode=f.data->>'mode' AND e.actual_record IS NOT DISTINCT FROM nullif(f.data->>'actual_record','')::uuid AND e.attribute IS NOT DISTINCT FROM terms->>'attribute' AND e.amount=(terms->>'amount')::numeric AND e.snapshot=terms->'snapshot','event fulfillment evidence mismatch');
  FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'event_fallback',e.id,idx,terms->>'class',e.tick);expected:=expected+1;END LOOP;
 END LOOP;
 PERFORM rpg.require(expected=tycoon.event_credit_count(op) AND (SELECT count(*) FROM tycoon.event_resolution WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') x WHERE x->>'action'='tycoon.resolve_event'),'event fulfillment coverage mismatch');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.type='tycoon.event_delivery' AND r.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.event_resolution er WHERE er.actual_record=r.id AND er.operation_id=op AND er.snapshot=to_jsonb(r))),'unlinked event delivery mutation');
 RETURN jsonb_build_object('status','ok','resolutions',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.event_resolution x WHERE x.operation_id=op)));
END $$;
ALTER TABLE tycoon.event_resolution ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.event_resolution FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.resolve_event','tycoon','tycoon.resolve_event(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
