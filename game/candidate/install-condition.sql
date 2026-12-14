-- Phase 9M: condition, real recovery intervals and exact ordinary healing.
CREATE TABLE tycoon.condition_step(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL UNIQUE,tick bigint NOT NULL,
 kind text NOT NULL CHECK(kind IN('assess','exposure','rest','remedy','conflict','risk')),
 prior_id uuid REFERENCES tycoon.condition_step(id),activation_id uuid UNIQUE REFERENCES tycoon.reward_activation(id),
 before_state jsonb NOT NULL,after_state jsonb NOT NULL,evidence jsonb NOT NULL
);
CREATE FUNCTION tycoon.condition_at(rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s jsonb;g tycoon.genesis_receipt%ROWTYPE;
BEGIN
 SELECT after_state INTO s FROM tycoon.condition_step WHERE revision<rev ORDER BY revision DESC LIMIT 1;
 IF FOUND THEN RETURN s;END IF;
 SELECT * INTO g FROM tycoon.genesis_receipt WHERE revision<rev;
 IF FOUND THEN RETURN jsonb_build_object('label','impaired','symptom','ordinary opening impairment','ordinary',true,'recovery_n','0');END IF;
 RETURN jsonb_build_object('label','unassessed','symptom','','ordinary',false,'recovery_n','0');
END $$;
CREATE FUNCTION tycoon.condition_rank(label_value text) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE n integer;
BEGIN
 n:=CASE label_value WHEN 'unassessed' THEN -1 WHEN 'healthy' THEN 0 WHEN 'impaired' THEN 1 WHEN 'injured' THEN 2 WHEN 'critical' THEN 3 END;
 PERFORM rpg.require(n IS NOT NULL,'unknown condition');RETURN n;
END $$;
CREATE FUNCTION tycoon.condition_new(label_value text,symptom text,ordinary boolean) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(tycoon.condition_rank(label_value)>=0 AND (label_value='healthy' OR length(trim(symptom))>0) AND (NOT ordinary OR label_value='impaired'),'actual described condition required');
 RETURN jsonb_build_object('label',label_value,'symptom',CASE WHEN label_value='healthy' THEN '' ELSE symptom END,'ordinary',ordinary,'recovery_n','0');
END $$;
CREATE FUNCTION tycoon.condition_terms(v jsonb,p uuid,rev bigint,t bigint,op uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE b jsonb:=tycoon.condition_at(rev);a jsonb;prior uuid;kind_value text:=v->>'kind';prior_tick bigint;ft bigint;gain numeric;threshold numeric;total numeric;
 treatment rpg.records%ROWTYPE;activation tycoon.reward_activation%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;cf tycoon.conflict_receipt%ROWTYPE;ar uuid;risk_result jsonb;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','kind','prior_id','label','symptom','ordinary','from_tick','treatment_id','activation_fact','conflict_id','consent','basis'],ARRAY['principal','kind','prior_id','label','symptom','ordinary','from_tick','treatment_id','activation_fact','conflict_id','consent','basis']);
 PERFORM rpg.nonempty(v->>'basis');PERFORM rpg.require(v->>'principal'=p::text,'actual principal condition required');
 SELECT id INTO prior FROM tycoon.condition_step WHERE revision<rev ORDER BY revision DESC LIMIT 1;
 PERFORM rpg.require(prior IS NOT DISTINCT FROM nullif(v->>'prior_id','')::uuid,'condition history mismatch');
 SELECT coalesce((SELECT (o.receipt->>'tick')::bigint FROM rpg.operations o WHERE o.committed_revision<rev AND o.status='committed' ORDER BY o.committed_revision DESC LIMIT 1),0) INTO prior_tick;
 ft:=rpg.uint(v->'from_tick');PERFORM rpg.require(ft>=prior_tick AND ft<=t,'actual authorized condition interval required');
 PERFORM rpg.require((kind_value='rest' OR ft=t) AND (kind_value='rest' OR v->>'treatment_id'='') AND (kind_value='remedy' OR v->>'activation_fact'='') AND (kind_value IN('conflict','risk') OR v->>'conflict_id'=''),'unrelated condition inputs');
 IF kind_value='assess' THEN
  PERFORM rpg.require(b->>'label'='unassessed','assessment cannot reset established condition');
  a:=tycoon.condition_new(v->>'label',v->>'symptom',(v->>'ordinary')::boolean);
 ELSIF kind_value='exposure' THEN
  PERFORM rpg.require(tycoon.condition_rank(v->>'label')>tycoon.condition_rank(b->>'label') AND b->>'label'<>'unassessed','actual worsening condition required');
  a:=tycoon.condition_new(v->>'label',v->>'symptom',(v->>'ordinary')::boolean);
 ELSIF kind_value='rest' THEN
  PERFORM rpg.require(b->>'label' IN('impaired','injured','critical') AND v->'consent'='true'::jsonb AND ft<t AND v->>'label'=b->>'label' AND v->>'symptom'=b->>'symptom' AND v->'ordinary'=b->'ordinary','actual voluntary recovery interval and current symptoms required');
  IF b->>'label'='critical' OR b->>'label'='injured' OR b->'ordinary'<>'true'::jsonb THEN
   SELECT * INTO STRICT treatment FROM rpg.records WHERE id=nullif(v->>'treatment_id','')::uuid AND type='tycoon.treatment' AND entity_id=p AND NOT archived AND revision<rev;
   PERFORM rpg.require(treatment.data->>'condition_id'=coalesce(prior::text,'') AND treatment.data->>'symptom'=b->>'symptom' AND treatment.data->'adequate'='true'::jsonb,'actual adequate specific treatment required');
   PERFORM rpg.nonempty(treatment.data->>'basis');
  ELSE PERFORM rpg.require(v->>'treatment_id'='','ordinary rest does not require treatment');END IF;
  threshold:=CASE b->>'label' WHEN 'impaired' THEN 480 WHEN 'injured' THEN 2880 ELSE 10080 END;
  gain:=(t-ft)*tycoon.attribute_at('CON',rev,ft)/100;
  total:=(b->>'recovery_n')::numeric+gain;
  a:=CASE WHEN total>=threshold THEN tycoon.condition_new('healthy','',false) ELSE b||jsonb_build_object('recovery_n',total::text) END;
 ELSIF kind_value='remedy' THEN
  PERFORM rpg.require(v->'consent'='true'::jsonb,'actual voluntary remedy required');
  SELECT * INTO STRICT activation FROM tycoon.reward_activation WHERE fact_id=(v->>'activation_fact')::uuid AND operation_id=op AND revision=rev AND tick=t;
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=activation.delivery_id AND principal=p;
  PERFORM rpg.require((d.entry_id IN('R5-1-A','R5-1-B') AND b->>'label'='impaired' AND b->'ordinary'='true'::jsonb AND (d.entry_id='R5-1-B' OR b->>'symptom' IN('ordinary fatigue','ordinary illness'))) OR (d.entry_id IN('R5-5-A','R5-5-B') AND b->>'label' IN('impaired','injured','critical') AND NOT(b->'ordinary'='true'::jsonb) AND v->>'label'='healthy'),'actual compatible ordinary or higher-order damage remedy required');
  ar:=activation.id;a:=tycoon.condition_new('healthy','',false);
 ELSIF kind_value='risk' THEN
  SELECT jsonb_build_object('before',ba.condition_before,'after',ba.condition_after,'failure',ba.assessment_snapshot->'failure_condition') INTO STRICT risk_result FROM tycoon.breakthrough_attempt ba WHERE ba.source_id=(v->>'conflict_id')::uuid AND ba.operation_id=op AND ba.revision=rev AND ba.tick=t AND ba.principal=p;
  PERFORM rpg.require(v->'consent'='true'::jsonb AND b=risk_result->'before' AND v->>'label'=risk_result#>>'{failure,label}' AND v->>'symptom'=risk_result#>>'{failure,symptom}' AND v->'ordinary'=risk_result#>'{failure,ordinary}','actual precommitted risk condition consequence required');
  a:=risk_result->'after';
 ELSIF kind_value='conflict' THEN
  SELECT * INTO STRICT cf FROM tycoon.conflict_receipt WHERE id=(v->>'conflict_id')::uuid AND operation_id=op AND revision=rev AND tick=t;
  PERFORM rpg.require(cf.principal=p AND cf.outcome->>'label'=v->>'label' AND cf.outcome->>'symptom'=v->>'symptom' AND cf.outcome->'ordinary'=v->'ordinary' AND tycoon.condition_rank(v->>'label')>tycoon.condition_rank(b->>'label'),'actual conflict injury consequence required');
  a:=tycoon.condition_new(v->>'label',v->>'symptom',(v->>'ordinary')::boolean);
 ELSE RAISE EXCEPTION 'unsupported condition transition' USING ERRCODE='22023';END IF;
 RETURN jsonb_build_object('prior_id',prior,'activation_id',ar,'before',b,'after',a);
END $$;
CREATE FUNCTION tycoon.condition_record(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;q jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.condition_record');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.condition_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 q:=tycoon.condition_terms(f.data,p,rev,t,op);
 INSERT INTO tycoon.condition_step VALUES(f.id,p,op,rev,t,f.data->>'kind',nullif(q->>'prior_id','')::uuid,nullif(q->>'activation_id','')::uuid,q->'before',q->'after',f.data);
 RETURN jsonb_build_object('status','recorded','condition',q#>>'{after,label}');
END $$;
CREATE FUNCTION tycoon.healing_allowed(ctx jsonb,delivery_ref uuid,fact_ref uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.reward_delivery d WHERE d.id=delivery_ref AND d.entry_id IN('R5-1-A','R5-1-B') AND EXISTS(SELECT 1 FROM rpg.events e WHERE e.id=fact_ref AND e.type='tycoon.activation_fact' AND e.operation_id=(ctx->>'request_id')::uuid AND e.revision=(ctx->>'revision')::bigint AND e.data->>'delivery_id'=d.id::text))
$$;
CREATE FUNCTION tycoon.condition_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;s tycoon.condition_step%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR s IN SELECT * FROM tycoon.condition_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=s.id AND type='tycoon.condition_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=s.tick;
  q:=tycoon.condition_terms(f.data,p,rev,s.tick,op);
  PERFORM rpg.require(s.principal=p AND s.revision=rev AND s.kind=f.data->>'kind' AND s.prior_id IS NOT DISTINCT FROM nullif(q->>'prior_id','')::uuid AND s.activation_id IS NOT DISTINCT FROM nullif(q->>'activation_id','')::uuid AND s.before_state=q->'before' AND s.after_state=q->'after' AND s.evidence=f.data,'condition receipt mismatch');
  IF s.kind='rest' THEN
   PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.activity a WHERE a.operation_id=op AND a.from_tick<s.tick AND a.to_tick>rpg.uint(f.data->'from_tick')) AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step c WHERE c.operation_id=op AND c.from_tick<s.tick AND c.to_tick>rpg.uint(f.data->'from_tick')),'no double-count active recovery time');
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.condition_step WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.condition_record') AND NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.operation_id=op AND (a.entry_id IN('R5-1-A','R5-1-B') OR (a.entry_id IN('R5-5-A','R5-5-B') AND tycoon.condition_at(rev)->>'label' IN('injured','critical'))) AND NOT EXISTS(SELECT 1 FROM tycoon.condition_step cs WHERE cs.activation_id=a.id AND cs.operation_id=op AND cs.kind='remedy')),'condition and exact healing coverage');
 RETURN jsonb_build_object('status','ok','condition',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.condition_step x WHERE operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_condition(i uuid,rev bigint,epoch bigint,cfg text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'condition',tycoon.condition_at(rev+1)-'recovery_n');
END $$;
ALTER TABLE tycoon.condition_step ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.condition_step FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES('tycoon.condition_record','tycoon','tycoon.condition_record(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
