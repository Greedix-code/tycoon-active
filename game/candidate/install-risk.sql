-- Phase 9N: disclosed premature breakthrough, dedicated draw and exact conserved state.
CREATE TABLE tycoon.breakthrough_attempt(
 source_id uuid PRIMARY KEY REFERENCES rpg.events(id),assessment_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),
 principal uuid NOT NULL REFERENCES rpg.entities(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 revision bigint NOT NULL UNIQUE,tick bigint NOT NULL,threshold bigint NOT NULL CHECK(threshold BETWEEN 1 AND 999999999),
 draw_id uuid NOT NULL UNIQUE REFERENCES rpg.draws(id),success boolean NOT NULL,assessment_snapshot jsonb NOT NULL,
 before_state jsonb NOT NULL,after_state jsonb NOT NULL,condition_before jsonb NOT NULL,condition_after jsonb NOT NULL
);
CREATE FUNCTION tycoon.risk_terms(v jsonb,p uuid,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE d jsonb:=v->'details'; b jsonb:=tycoon.cultivation_at(rev,t); h jsonb:=tycoon.condition_at(rev); rr rpg.records%ROWTYPE;m tycoon.cultivation_method%ROWTYPE;
 r integer:=(b->>'realm')::integer;s integer:=(b->>'stage')::integer;g numeric:=(b->>'foundation')::numeric;
 progress_value numeric;insight numeric;stability numeric;scope_value numeric;score numeric;bound_value bigint;win jsonb;loss jsonb;injury jsonb;cap numeric;
BEGIN
 PERFORM rpg.keys(d,ARRAY['consent','assessment_id'],ARRAY['consent','assessment_id']);
 PERFORM rpg.require(v->>'kind'='risk_breakthrough' AND v->>'principal'=p::text AND v->>'method_id'=b->>'method_id' AND r>0 AND h->>'label' IN('healthy','impaired') AND d->'consent'='true'::jsonb,'actual voluntary known current method and suitable condition required');
 PERFORM rpg.require(rpg.uint(v->'from_tick')=t AND rpg.uint(v->'to_tick')=t AND rpg.uint(v->'engaged')=0 AND v->>'compatibility'='','premature attempt is dedicated zero-time transition');
 SELECT * INTO STRICT rr FROM rpg.records WHERE id=(d->>'assessment_id')::uuid AND type='tycoon.risk_assessment' AND entity_id=p AND revision<rev AND visibility='private' AND NOT archived;
 PERFORM rpg.require(rr.data->>'state_digest'=rpg.digest(b) AND rr.data->>'condition_digest'=rpg.digest(h) AND rr.data->>'method_id'=b->>'method_id' AND rr.data->>'realm'=r::text AND rr.data->>'disclosed_tick'=t::text,'disclosed exact current readiness and consequence required');
 PERFORM rpg.nonempty(rr.data->>'basis');PERFORM rpg.nonempty(rr.data->>'deficiency');PERFORM rpg.nonempty(rr.data->>'failure_symptom');
 SELECT * INTO STRICT m FROM tycoon.cultivation_method WHERE id=(b->>'method_id')::uuid AND principal=p AND revision<rev;
 PERFORM rpg.require(r>=rpg.uint(m.terms->'min_realm') AND (rpg.uint(m.terms->'max_realm')=0 OR r+1<=rpg.uint(m.terms->'max_realm')),'actual method must cover both realms');
 progress_value:=CASE WHEN s=10 THEN 1 ELSE least(1,((s-1)*tycoon.stage_work_n(r)+(b->>'work_n')::numeric+CASE WHEN g>=2 THEN tycoon.stage_work_n(r) ELSE 0 END)/(9*tycoon.stage_work_n(r))) END;
 insight:=tycoon.decimal(rr.data->'insight');stability:=tycoon.decimal(rr.data->'stability');scope_value:=tycoon.decimal(rr.data->'scope');
 PERFORM rpg.require(insight>0 AND stability>0 AND scope_value>=1 AND progress_value>0,'actual insight, stability, progress and applicable technique required; absent scope is not a gamble');
 score:=least(progress_value,insight,stability,scope_value);
 PERFORM rpg.require(score<1,'safe readiness must use deterministic breakthrough');
 bound_value:=greatest(1,least(999999999,floor(score*1000000000)))::bigint;
 -- Successful premature advance gives no conventional foundation gain; failure preserves cultivation and causes the disclosed repairable injury.
 win:=b||jsonb_build_object('realm',r+1,'stage',1,'work_n',CASE WHEN s=10 THEN b->>'work_n' ELSE '0' END);
 loss:=b;injury:=tycoon.condition_new('injured',rr.data->>'failure_symptom',false);
 cap:=tycoon.qi_capacity(win,m.terms,tycoon.effect_total('modifier','qi_capacity','multiply',rev,t));
 PERFORM rpg.require((win->>'qi_n')::numeric<=cap*480,'premature success cannot silently discard current Qi');
 RETURN jsonb_build_object('assessment',to_jsonb(rr),'threshold',bound_value,'before',b,'success_state',win,'failure_state',loss,'condition_before',h,'success_condition',h,'failure_condition',injury,
 'readiness',jsonb_build_object('progress',progress_value::text,'insight',insight::text,'stability',stability::text,'scope',scope_value::text));
END $$;
CREATE FUNCTION tycoon.risk_prepare(ctx jsonb,fid uuid,v jsonb) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid;q jsonb;roll jsonb;ok boolean;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.major_breakthrough');PERFORM tycoon.guard(ctx,'tycoon.premature_risk');
 SELECT principal INTO STRICT p FROM tycoon.authority;
 q:=tycoon.risk_terms(v,p,rev,t);
 roll:=tycoon.day_draw(ctx,fid,'tycoon.breakthrough_risk',1000000000);
 ok:=(roll->>'result')::bigint<(q->>'threshold')::bigint;
 INSERT INTO tycoon.breakthrough_attempt VALUES(fid,(v#>>'{details,assessment_id}')::uuid,p,op,rev,t,(q->>'threshold')::bigint,(roll->>'id')::uuid,ok,q,q->'before',CASE WHEN ok THEN q->'success_state' ELSE q->'failure_state' END,q->'condition_before',CASE WHEN ok THEN q->'success_condition' ELSE q->'failure_condition' END);
END $$;
CREATE FUNCTION tycoon.risk_calculation(v jsonb,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a tycoon.breakthrough_attempt%ROWTYPE;
BEGIN
 SELECT * INTO STRICT a FROM tycoon.breakthrough_attempt WHERE assessment_id=(v#>>'{details,assessment_id}')::uuid AND revision=rev AND tick=t AND principal=(v->>'principal')::uuid;
 RETURN jsonb_build_object('before',a.before_state,'after',a.after_state,'preparation_id',NULL,'activation_id',NULL,'compatibility_id',NULL);
END $$;
CREATE FUNCTION tycoon.risk_draw_link(op uuid,draw_ref uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.breakthrough_attempt WHERE operation_id=op AND draw_id=draw_ref)
$$;
CREATE FUNCTION tycoon.risk_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;a tycoon.breakthrough_attempt%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;dr rpg.draws%ROWTYPE;ok boolean;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(req->'effects') e JOIN rpg.records rr ON rr.id::text=e#>>'{args,id}' WHERE rr.type='tycoon.risk_assessment' AND e->>'action' IN ('record.patch','record.archive')),'disclosed risk assessments immutable');
 FOR a IN SELECT * FROM tycoon.breakthrough_attempt WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=a.source_id AND type='tycoon.cultivation_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=a.tick;
  q:=tycoon.risk_terms(f.data,p,rev,a.tick);
  dr:=tycoon.read_draw(op,a.source_id,'tycoon.breakthrough_risk',1000000000,a.draw_id);ok:=dr.result<(q->>'threshold')::bigint;
  PERFORM rpg.require(req#>'{authorization,scopes}'@>'["tycoon.major_breakthrough","tycoon.premature_risk"]'::jsonb AND a.principal=p AND a.revision=rev AND a.assessment_id::text=f.data#>>'{details,assessment_id}' AND a.threshold=(q->>'threshold')::bigint AND a.assessment_snapshot=q AND a.success=ok AND a.before_state=q->'before' AND a.after_state=CASE WHEN ok THEN q->'success_state' ELSE q->'failure_state' END AND a.condition_before=q->'condition_before' AND a.condition_after=CASE WHEN ok THEN q->'success_condition' ELSE q->'failure_condition' END,'exact disclosed readiness, risk draw and outcome mismatch');
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.cultivation_step cs WHERE cs.source_id=a.source_id AND cs.kind='risk_breakthrough' AND cs.operation_id=op AND cs.before_state=a.before_state AND cs.after_state=a.after_state) AND EXISTS(SELECT 1 FROM tycoon.condition_step hs WHERE hs.operation_id=op AND hs.kind='risk' AND hs.evidence->>'conflict_id'=a.source_id::text AND hs.before_state=a.condition_before AND hs.after_state=a.condition_after),'atomic cultivation and condition consequence required');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.breakthrough_attempt WHERE operation_id=op)=(SELECT count(*) FROM tycoon.cultivation_step WHERE operation_id=op AND kind='risk_breakthrough'),'premature attempt coverage');
 RETURN jsonb_build_object('status','ok','risk',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.source_id),'[]') FROM tycoon.breakthrough_attempt x WHERE operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_risk(i uuid,rev bigint,epoch bigint,cfg text,assessment_ref uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;b jsonb;q jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.authority;b:=tycoon.cultivation_at(rev+1,f.tick);
 q:=tycoon.risk_terms(jsonb_build_object('principal',p,'kind','risk_breakthrough','method_id',b->>'method_id','from_tick',f.tick::text,'to_tick',f.tick::text,'engaged','0','compatibility','','details',jsonb_build_object('consent',true,'assessment_id',assessment_ref)),p,rev+1,f.tick);
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.breakthrough_attempt WHERE assessment_id=assessment_ref),'assessment already used');
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'assessment_id',assessment_ref,'readiness',q->'readiness','success_threshold',q->'threshold','probability_denominator',1000000000,'deficiency',q#>>'{assessment,data,deficiency}','success_realm',q#>'{success_state,realm}','success_foundation',q#>'{success_state,foundation}','success_work_consumed_n',((q#>>'{before,work_n}')::numeric-(q#>>'{success_state,work_n}')::numeric)::text,'work_denominator',12000,'failure_preserves_cultivation',true,'failure_condition',(q->'failure_condition')-'recovery_n','requires_explicit_authorization',true);
END $$;
ALTER TABLE tycoon.breakthrough_attempt ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.breakthrough_attempt FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
