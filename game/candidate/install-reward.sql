-- Candidate delivery and activation authority; testing only.
CREATE TABLE tycoon.adapter_catalog(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),doc jsonb NOT NULL);
INSERT INTO tycoon.adapter_catalog(doc) VALUES(:'adapters'::jsonb);
CREATE TABLE tycoon.reward_delivery(
 id uuid PRIMARY KEY,credit_id uuid NOT NULL REFERENCES tycoon.reward_grant(credit_id),ordinal integer NOT NULL CHECK(ordinal>0),
 principal uuid NOT NULL REFERENCES rpg.entities(id),entry_id text NOT NULL,adapter_digest text NOT NULL,
 fact_id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),actual_record uuid NOT NULL UNIQUE REFERENCES rpg.records(id),actual_snapshot jsonb NOT NULL,
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 UNIQUE(credit_id,ordinal)
);
CREATE TABLE tycoon.reward_activation(
 id uuid PRIMARY KEY,delivery_id uuid NOT NULL REFERENCES tycoon.reward_delivery(id),
 entry_id text NOT NULL,adapter_digest text NOT NULL,mode text NOT NULL CHECK(mode IN ('direct_mastery','voluntary')),
 fact_id uuid NOT NULL REFERENCES rpg.events(id),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 skill_id uuid REFERENCES tycoon.skill_registry(id),portion integer NOT NULL DEFAULT 1 CHECK(portion>0),UNIQUE(delivery_id,portion),UNIQUE(fact_id)
);
CREATE INDEX delivery_op ON tycoon.reward_delivery(operation_id);
CREATE INDEX activation_op ON tycoon.reward_activation(operation_id);
CREATE TABLE tycoon.reward_effect(
 activation_id uuid NOT NULL REFERENCES tycoon.reward_activation(id),ordinal integer NOT NULL CHECK(ordinal>0),
 domain text NOT NULL,target text NOT NULL,operation text NOT NULL CHECK(operation IN ('add','multiply')),value numeric NOT NULL CHECK(value>0),
 PRIMARY KEY(activation_id,ordinal)
);
CREATE INDEX reward_effect_target ON tycoon.reward_effect(domain,target,operation);
CREATE TABLE tycoon.mastery_award(
 activation_id uuid PRIMARY KEY REFERENCES tycoon.reward_activation(id),skill_id uuid NOT NULL REFERENCES tycoon.skill_registry(id),
 numerator numeric NOT NULL CHECK(numerator>=0),work_before numeric NOT NULL CHECK(work_before>=0),work_after numeric NOT NULL CHECK(work_after>=work_before),
 revision bigint NOT NULL,tick bigint NOT NULL
);
CREATE INDEX mastery_award_skill ON tycoon.mastery_award(skill_id,revision,tick);
ALTER TABLE tycoon.mastery_achievement ADD COLUMN activation_id uuid REFERENCES tycoon.reward_activation(id);
ALTER TABLE tycoon.mastery_achievement ALTER COLUMN activity_id DROP NOT NULL;
ALTER TABLE tycoon.mastery_achievement ADD CHECK((activity_id IS NULL)<>(activation_id IS NULL));
CREATE FUNCTION tycoon.adapter_for(entry text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT e FROM tycoon.adapter_catalog a CROSS JOIN LATERAL jsonb_array_elements(a.doc->'entries') e WHERE e->>'id'=entry
$$;
CREATE FUNCTION tycoon.catalog_entry(entry text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT e FROM tycoon.catalog a CROSS JOIN LATERAL jsonb_array_elements(a.doc->'entries') e WHERE e->>'id'=entry
$$;
CREATE FUNCTION tycoon.validate_adapters(expected text) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE doc_value jsonb; e jsonb; item jsonb; effect jsonb; n integer;
BEGIN
 SELECT doc INTO STRICT doc_value FROM tycoon.adapter_catalog;
 PERFORM rpg.require(rpg.digest(doc_value)=expected AND doc_value->>'version'='1' AND jsonb_typeof(doc_value->'entries')='array' AND (SELECT count(*)=162 AND count(DISTINCT x->>'id')=162 FROM jsonb_array_elements(doc_value->'entries') x),'adapter source or identity mismatch');
 FOR e IN SELECT value FROM jsonb_array_elements(doc_value->'entries') LOOP
  item:=tycoon.catalog_entry(e->>'id');
  PERFORM rpg.require(item IS NOT NULL AND e->>'source_effect_id'=e->>'id' AND e->'quantity'=item->'quantity' AND e->>'repeat'=item->>'repeat' AND e->'mechanical_effects_per_unit'='true'::jsonb AND jsonb_typeof(e->'mechanical_effects')='array','adapter catalog mismatch');
  PERFORM rpg.require(e->>'adapter' IN ('method_entitlement','permanent_enhancement','mastery_entitlement','item_delivery','consumable_delivery','blueprint_entitlement','title_delivery','access_entitlement','independent_service_or_introduction','nonliving_agent_delivery'),'unknown delivery adapter');
  IF e?'minimum_rank' THEN PERFORM rpg.require(e->>'adapter'='mastery_entitlement' AND (e->>'minimum_rank')::integer BETWEEN 4 AND 9,'invalid mastery mapping'); END IF;
  FOR effect IN SELECT value FROM jsonb_array_elements(e->'mechanical_effects') LOOP
   PERFORM rpg.keys(effect,ARRAY['domain','target','operation','value'],ARRAY['domain','target','operation','value']);
   PERFORM rpg.require(effect->>'operation' IN ('add','multiply') AND (effect->>'value')~'^[1-9][0-9]*$' AND EXISTS(SELECT 1 FROM jsonb_each('{"base":["STR","AGI","CON","qi_purity"],"affinity":["learning"],"modifier":["INT","qi_capacity","cultivation_efficiency","SPI","CON","COM","qi_purity"],"capability":["law_compatibility_slot"],"work":["cultivation"]}'::jsonb) x WHERE x.key=effect->>'domain' AND x.value?(effect->>'target')),'invalid numeric effect');
  END LOOP;
 END LOOP;
END $$;
CREATE FUNCTION tycoon.effect_total(domain_value text,target_value text,op_value text,rev bigint,through_tick bigint) RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE n numeric:=CASE WHEN op_value='multiply' THEN 1 ELSE 0 END; v numeric;
BEGIN
 PERFORM rpg.require(op_value IN ('add','multiply'),'invalid effect operation');
 FOR v IN SELECT e.value FROM tycoon.reward_effect e JOIN tycoon.reward_activation a ON a.id=e.activation_id WHERE e.domain=domain_value AND e.target=target_value AND e.operation=op_value AND a.revision<rev AND a.tick<=through_tick ORDER BY a.revision,e.activation_id,e.ordinal LOOP
  n:=CASE WHEN op_value='multiply' THEN n*v ELSE n+v END;
 END LOOP;
 RETURN n;
END $$;
CREATE OR REPLACE FUNCTION tycoon.prior_numerator(kind text,target text,rev bigint,through_tick bigint DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT sum(e.numerator) FROM tycoon.progress_entry e WHERE e.kind=prior_numerator.kind AND e.target=prior_numerator.target AND e.revision<rev AND (through_tick IS NULL OR e.to_tick<=through_tick)),0)
 +CASE WHEN kind='learning' THEN coalesce((SELECT sum(m.numerator) FROM tycoon.mastery_award m WHERE m.skill_id=target::uuid AND m.revision<rev AND (through_tick IS NULL OR m.tick<=through_tick)),0) ELSE 0 END
$$;
-- Qualitative outcomes use a private, actual knowledge/capability record and the immutable activation fact.
-- No separate NPC progression model or invented numerical benefits.
CREATE FUNCTION tycoon.reward_recipient(d tycoon.reward_delivery,v jsonb) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE recipient uuid:=coalesce(nullif(v->>'recipient_id','')::uuid,d.principal);
BEGIN
 PERFORM rpg.require(recipient=d.principal OR (right(d.entry_id,2)='-B' AND tycoon.adapter_for(d.entry_id)->>'adapter' IN ('mastery_entitlement','method_entitlement')),'only transferable learner rewards may name another recipient');
 RETURN recipient;
END $$;
CREATE FUNCTION tycoon.qualitative_material(entry text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT entry IN('R5-5-A','R5-5-B','R5-6-A','R5-6-B','R5-8-A','R5-8-B','R5-9-A','R5-9-B')
$$;
CREATE FUNCTION tycoon.reward_outcome(d tycoon.reward_delivery,f rpg.events) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE recipient uuid:=tycoon.reward_recipient(d,f.data); outcome uuid:=nullif(f.data->>'outcome_id','')::uuid; r rpg.records%ROWTYPE; effect text:=tycoon.catalog_entry(d.entry_id)->>'effect';
BEGIN
 IF NOT tycoon.qualitative_material(d.entry_id) AND recipient=d.principal THEN
  PERFORM rpg.require(outcome IS NULL,'unexpected qualitative outcome');RETURN NULL;
 END IF;
 PERFORM rpg.require(f.data->'consent'='true'::jsonb AND outcome IS NOT NULL,'actual consent and durable qualitative outcome required');
 SELECT * INTO STRICT r FROM rpg.records WHERE id=outcome AND type='tycoon.knowledge' AND entity_id=recipient AND visibility='private' AND NOT archived AND revision=f.revision;
 PERFORM rpg.require(r.data->>'source'='system.reward:'||d.id::text AND r.data->>'subject_id'=recipient::text AND r.data->>'confidence'='verified' AND r.data->>'disclosed_tick'=f.tick::text AND left(r.data->>'claim',length(effect)+3)=effect||' | ' AND length(trim(substr(r.data->>'claim',length(effect)+4)))>0,'actual scoped catalog effect and grounded outcome required');
 RETURN outcome;
END $$;
CREATE FUNCTION tycoon.apply_adapter(ctx jsonb,delivery uuid,fact uuid,mode_value text,skill_ref uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE; activation_fact rpg.events%ROWTYPE; recipient uuid; outcome uuid; a jsonb; effect jsonb; activation uuid; i integer:=0; portion_value integer; min_rank integer; threshold numeric; prior_n numeric; delta numeric; before_w numeric; after_w numeric; rev bigint:=(ctx->>'revision')::bigint; tick_value bigint:=rpg.uint(ctx->'tick'); op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery;
 SELECT * INTO STRICT activation_fact FROM rpg.events WHERE id=fact;
 recipient:=tycoon.reward_recipient(d,activation_fact.data);
 outcome:=tycoon.reward_outcome(d,activation_fact);
 PERFORM rpg.require(recipient=d.principal OR EXISTS(SELECT 1 FROM rpg.entities WHERE id=recipient AND type='tycoon.actor' AND NOT archived),'actual willing learner identity required');
 a:=tycoon.adapter_for(d.entry_id);
 PERFORM rpg.require(a IS NOT NULL AND d.tick<=tick_value AND mode_value IN ('direct_mastery','voluntary') ,'invalid activation or replay');
 PERFORM rpg.require((mode_value='direct_mastery' AND a->>'adapter'='mastery_entitlement' AND right(d.entry_id,2)='-A') OR (mode_value='voluntary' AND (a->>'adapter' IN ('permanent_enhancement','consumable_delivery','mastery_entitlement','method_entitlement'))),'unsupported or automatic delivery-only activation');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.material_stock WHERE delivery_id=d.id) OR tycoon.material_quantitative(d.entry_id) OR tycoon.healing_allowed(ctx,d.id,fact) OR (tycoon.qualitative_material(d.entry_id) AND outcome IS NOT NULL),'qualitative material outcome requires its actual domain consumer; retain stock');
 SELECT count(*)::integer+1 INTO portion_value FROM tycoon.reward_activation WHERE delivery_id=d.id;
 PERFORM rpg.require(portion_value<=coalesce((SELECT portions FROM tycoon.material_stock WHERE delivery_id=d.id),1) AND NOT(a->>'adapter'='method_entitlement' AND right(d.entry_id,2)='-A'),'actual unused portion or voluntary entitlement required');
 IF a?'minimum_rank' AND recipient=d.principal THEN
  PERFORM rpg.require(skill_ref IS NOT NULL AND EXISTS(SELECT 1 FROM tycoon.skill_registry WHERE id=skill_ref AND principal=d.principal),'actual registered mastery scope required');
 ELSE PERFORM rpg.require(skill_ref IS NULL,'unexpected mastery scope'); END IF;
 -- Quantitative effects are persisted as immutable exact facts, not arbitrary GM-supplied numbers.
 -- Qualitative capabilities still require the actual delivery/activation evidence and domain consumer.
 activation:=tycoon.id_for(d.id,CASE WHEN portion_value=1 THEN 'activation' ELSE 'activation:'||portion_value END);
 INSERT INTO tycoon.reward_activation VALUES(activation,d.id,d.entry_id,d.adapter_digest,mode_value,fact,op,rev,tick_value,skill_ref,portion_value);
 FOR effect IN SELECT value FROM jsonb_array_elements(a->'mechanical_effects') LOOP
  i:=i+1;
  INSERT INTO tycoon.reward_effect VALUES(activation,i,effect->>'domain',effect->>'target',effect->>'operation',tycoon.decimal(effect->'value'));
 END LOOP;
 IF a?'minimum_rank' AND recipient=d.principal THEN
  min_rank:=(a->>'minimum_rank')::integer; threshold:=power(10::numeric,min_rank-1)*12000;
  prior_n:=tycoon.prior_numerator('learning',skill_ref::text,rev);
  delta:=greatest(0,threshold-prior_n);
  PERFORM rpg.require(right(d.entry_id,2)<>'-B' OR delta>0,'select a distinct eligible mastery specialty');
  before_w:=tycoon.work_fixed('learning',prior_n); after_w:=tycoon.work_fixed('learning',prior_n+delta);
  INSERT INTO tycoon.mastery_award VALUES(activation,skill_ref,delta,before_w,after_w,rev,tick_value);
  PERFORM tycoon.settle_mastery(ctx,d.principal,skill_ref,activation,before_w,after_w,activation);
 END IF;
 IF a->>'adapter'='method_entitlement' THEN PERFORM tycoon.comprehend_reward(ctx,d.id,activation);END IF;
 RETURN activation;
END $$;
CREATE FUNCTION tycoon.deliver(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; g tycoon.reward_grant%ROWTYPE; r rpg.records%ROWTYPE; v jsonb; a jsonb; ordinal_value integer; delivery_ref uuid; skill_ref uuid; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; tick_value bigint:=rpg.uint(ctx->'tick'); ad text;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.deliver'); PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.delivery_fact' AND visibility='private'; v:=f.data;
 PERFORM rpg.keys(v,ARRAY['credit_id','ordinal','entry_id','actual_record','skill_id','basis'],ARRAY['credit_id','ordinal','entry_id','actual_record','skill_id','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=(v->>'credit_id')::uuid;
 SELECT * INTO STRICT r FROM rpg.records WHERE rpg.records.id=(v->>'actual_record')::uuid AND NOT archived;
 ordinal_value:=rpg.uint(v->'ordinal')::integer; skill_ref:=nullif(v->>'skill_id','')::uuid;
 a:=tycoon.adapter_for(g.entry_id); SELECT rpg.digest(doc) INTO STRICT ad FROM tycoon.adapter_catalog;
 PERFORM rpg.require(f.tick=tick_value AND f.revision<=rev AND g.tick<=tick_value AND ordinal_value BETWEEN 1 AND g.quantity AND g.entry_id=v->>'entry_id' AND r.entity_id=g.principal AND ad=ctx#>>'{module_config,adapter_digest}','invalid actual delivery evidence');
 IF a->>'adapter'='title_delivery' THEN
  PERFORM rpg.require(r.type='tycoon.asset_title' AND tycoon.decimal(r.data->'ownership_fraction')=1 AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=(r.data->>'asset_id')::uuid AND e.type IN ('tycoon.asset','tycoon.organization') AND NOT archived),'actual full ownership title required');
 ELSE
  PERFORM rpg.require(r.type='tycoon.reward_instance' AND r.visibility='private' AND r.data->>'credit_id'=g.credit_id::text AND rpg.uint(r.data->'ordinal')=ordinal_value AND r.data->>'entry_id'=g.entry_id AND r.data->>'adapter'=a->>'adapter','actual reward instance identity mismatch');
  PERFORM rpg.nonempty(r.data->>'basis'); PERFORM rpg.nonempty(r.data->>'description');
 END IF;
 IF a->>'adapter'='mastery_entitlement' AND right(g.entry_id,2)='-A' THEN
  PERFORM rpg.require(skill_ref IS NOT NULL,'direct mastery requires actual skill scope');
 ELSE PERFORM rpg.require(skill_ref IS NULL,'unexpected delivery mastery scope'); END IF;
 delivery_ref:=tycoon.id_for(g.credit_id,'delivery:'||ordinal_value);
 INSERT INTO tycoon.reward_delivery VALUES(delivery_ref,g.credit_id,ordinal_value,g.principal,g.entry_id,ad,f.id,r.id,to_jsonb(r),op,rev,tick_value);
 PERFORM tycoon.title_reward(ctx,delivery_ref);
 PERFORM tycoon.equity_reward(ctx,delivery_ref);
 PERFORM tycoon.comprehend_reward(ctx,delivery_ref);
 PERFORM tycoon.material_receive(ctx,delivery_ref);
 IF skill_ref IS NOT NULL THEN PERFORM tycoon.apply_adapter(ctx,delivery_ref,f.id,'direct_mastery',skill_ref); END IF;
 RETURN jsonb_build_object('delivery_id',delivery_ref,'credit_id',g.credit_id,'ordinal',ordinal_value,'status','delivered');
END $$;
CREATE FUNCTION tycoon.activate(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; r tycoon.reward_delivery%ROWTYPE; a uuid; v jsonb; skill_ref uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.activate'); PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.activation_fact' AND visibility='private'; v:=f.data;
 PERFORM rpg.keys(v,ARRAY['delivery_id','entry_id','consent','skill_id','basis','recipient_id','outcome_id'],ARRAY['delivery_id','entry_id','consent','skill_id','basis']);
 SELECT * INTO STRICT r FROM tycoon.reward_delivery WHERE id=(v->>'delivery_id')::uuid;
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require(v->'consent'='true'::jsonb AND f.tick=rpg.uint(ctx->'tick') AND f.revision=(ctx->>'revision')::bigint AND f.operation_id=(ctx->>'request_id')::uuid AND v->>'entry_id'=r.entry_id,'explicit actual activation consent required');
 skill_ref:=nullif(v->>'skill_id','')::uuid;
 a:=tycoon.apply_adapter(ctx,r.id,f.id,'voluntary',skill_ref);
 RETURN jsonb_build_object('activation_id',a,'delivery_id',r.id,'status','activated');
END $$;
CREATE FUNCTION tycoon.reward_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; d tycoon.reward_delivery%ROWTYPE; a tycoon.reward_activation%ROWTYPE; g tycoon.reward_grant%ROWTYPE; f rpg.events%ROWTYPE; m jsonb; expected jsonb; actual jsonb; ad text;
BEGIN
 SELECT rpg.digest(doc) INTO STRICT ad FROM tycoon.adapter_catalog;
 FOR d IN SELECT * FROM tycoon.reward_delivery WHERE operation_id=op LOOP
  SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=d.credit_id;
  SELECT * INTO STRICT f FROM rpg.events WHERE id=d.fact_id;
  PERFORM rpg.require(d.id=tycoon.id_for(d.credit_id,'delivery:'||d.ordinal) AND d.principal=g.principal AND d.entry_id=g.entry_id AND d.ordinal BETWEEN 1 AND g.quantity AND d.adapter_digest=ad AND f.type='tycoon.delivery_fact' AND f.visibility='private' AND f.tick=d.tick AND f.data->>'credit_id'=d.credit_id::text AND rpg.uint(f.data->'ordinal')=d.ordinal AND f.data->>'entry_id'=d.entry_id AND f.data->>'actual_record'=d.actual_record::text AND d.actual_snapshot->>'id'=d.actual_record::text AND d.actual_snapshot->>'entity_id'=d.principal::text,'delivery verification mismatch');
  m:=tycoon.adapter_for(d.entry_id);
  IF m->>'adapter'='title_delivery' THEN
   PERFORM rpg.require(d.actual_snapshot->>'type'='tycoon.asset_title' AND tycoon.decimal(d.actual_snapshot#>'{data,ownership_fraction}')=1,'delivered title mismatch');
  ELSE
   PERFORM rpg.require(d.actual_snapshot->>'type'='tycoon.reward_instance' AND d.actual_snapshot#>>'{data,credit_id}'=d.credit_id::text AND rpg.uint(d.actual_snapshot#>'{data,ordinal}')=d.ordinal AND d.actual_snapshot#>>'{data,entry_id}'=d.entry_id AND d.actual_snapshot#>>'{data,adapter}'=m->>'adapter','delivered instance mismatch');
  END IF;
  IF m->>'adapter'='mastery_entitlement' AND right(d.entry_id,2)='-A' THEN
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.reward_activation x WHERE x.delivery_id=d.id AND x.mode='direct_mastery' AND x.operation_id=op),'missing direct mastery');
  END IF;
 END LOOP;
 FOR a IN SELECT * FROM tycoon.reward_activation WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=a.delivery_id;
  SELECT * INTO STRICT f FROM rpg.events WHERE id=a.fact_id;
  m:=tycoon.adapter_for(a.entry_id);
  PERFORM rpg.require(a.id=tycoon.id_for(d.id,CASE WHEN a.portion=1 THEN 'activation' ELSE 'activation:'||a.portion END) AND a.portion=(SELECT count(*) FROM tycoon.reward_activation prior WHERE prior.delivery_id=d.id AND prior.revision<=a.revision) AND a.portion<=coalesce((SELECT portions FROM tycoon.material_stock WHERE delivery_id=d.id),1) AND a.entry_id=d.entry_id AND a.adapter_digest=ad AND d.tick<=a.tick AND f.tick=a.tick,'activation identity mismatch');
  IF a.mode='direct_mastery' THEN
   PERFORM rpg.require(m->>'adapter'='mastery_entitlement' AND right(d.entry_id,2)='-A' AND f.id=d.fact_id AND f.type='tycoon.delivery_fact' AND f.data->>'skill_id'=a.skill_id::text,'direct mastery evidence mismatch');
  ELSE
   PERFORM rpg.require(f.type='tycoon.activation_fact' AND f.visibility='private' AND f.data->'consent'='true'::jsonb AND f.data->>'delivery_id'=d.id::text AND f.data->>'entry_id'=d.entry_id AND nullif(f.data->>'skill_id','')::uuid IS NOT DISTINCT FROM a.skill_id,'activation consent mismatch');
  END IF;
  PERFORM tycoon.reward_outcome(d,f);
  expected:=m->'mechanical_effects';
  SELECT coalesce(jsonb_agg(jsonb_build_object('domain',e.domain,'target',e.target,'operation',e.operation,'value',e.value::text) ORDER BY e.ordinal),'[]') INTO actual FROM tycoon.reward_effect e WHERE e.activation_id=a.id;
  PERFORM rpg.require(expected=actual AND ((m?'minimum_rank') AND tycoon.reward_recipient(d,f.data)=d.principal)=EXISTS(SELECT 1 FROM tycoon.mastery_award x WHERE x.activation_id=a.id),'exact reward effect or mastery mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations o CROSS JOIN LATERAL jsonb_array_elements(o.request->'effects') e JOIN rpg.events outcome_event ON outcome_event.type='tycoon.activation_fact' AND outcome_event.data->>'outcome_id'=e#>>'{args,id}' JOIN tycoon.reward_activation ra ON ra.fact_id=outcome_event.id WHERE o.id=op AND e->>'action' IN ('record.patch','record.archive')),'durable reward outcome records immutable');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.reward_activation WHERE operation_id=op)<=1 AND NOT(EXISTS(SELECT 1 FROM tycoon.activity WHERE operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.reward_activation WHERE operation_id=op)),'dedicated reward activation/progression operations');
 RETURN jsonb_build_object('status','ok','delivery',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.reward_delivery x WHERE operation_id=op)),'activation',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.reward_activation x WHERE operation_id=op)),'effects',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.activation_id,x.ordinal),'[]') FROM tycoon.reward_effect x JOIN tycoon.reward_activation y ON y.id=x.activation_id WHERE y.operation_id=op)),'mastery',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.activation_id),'[]') FROM tycoon.mastery_award x JOIN tycoon.reward_activation y ON y.id=x.activation_id WHERE y.operation_id=op)));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['adapter_catalog','reward_delivery','reward_activation','reward_effect','mastery_award'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES
 ('tycoon.deliver','tycoon','tycoon.deliver(jsonb,jsonb)'),
 ('tycoon.activate','tycoon','tycoon.activate(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
