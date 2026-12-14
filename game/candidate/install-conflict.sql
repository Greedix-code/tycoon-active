-- Phase 9M: precommitted actual conflict comparisons, one receipt and no rerolls.
CREATE TABLE tycoon.conflict_receipt(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),encounter_key text NOT NULL UNIQUE,
 principal uuid NOT NULL REFERENCES rpg.entities(id),opponent uuid NOT NULL REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 assessment_id uuid NOT NULL REFERENCES rpg.records(id),threshold bigint NOT NULL CHECK(threshold BETWEEN 0 AND 1000000000),
 draw_id uuid UNIQUE REFERENCES rpg.draws(id),success boolean NOT NULL,outcome jsonb NOT NULL,evidence jsonb NOT NULL,assessment_snapshot jsonb NOT NULL,
 CHECK((draw_id IS NULL)=(threshold IN(0,1000000000)))
);
CREATE FUNCTION tycoon.conflict_terms(v jsonb,p uuid,rev bigint,t bigint,auth jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE rr rpg.records%ROWTYPE;opponent_ref uuid;power_value numeric;other numeric;bound_value bigint;mode_value text;alt jsonb;before_state jsonb:=tycoon.condition_at(rev);
 skill_ref uuid;rank_value integer:=1;stat text;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','opponent','encounter_key','assessment_id','attribute','skill_id','mode','success','failure','consent','basis'],ARRAY['principal','opponent','encounter_key','assessment_id','attribute','skill_id','mode','success','failure','consent','basis']);
 PERFORM rpg.nonempty(v->>'encounter_key');PERFORM rpg.nonempty(v->>'basis');
 opponent_ref:=(v->>'opponent')::uuid;stat:=v->>'attribute';
 PERFORM rpg.require(v->>'principal'=p::text AND p<>opponent_ref AND v->'consent'='true'::jsonb AND stat IN('STR','AGI','CON','INT','COM','PER','SPI','CHA') AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=opponent_ref AND e.type='tycoon.actor' AND NOT archived),'actual voluntary conflict with independent actor required');
 SELECT * INTO STRICT rr FROM rpg.records WHERE id=(v->>'assessment_id')::uuid AND type='tycoon.conflict_profile' AND entity_id=opponent_ref AND revision<rev AND NOT archived AND visibility='private';
 PERFORM rpg.require(rr.data->>'attribute'=stat AND rr.data->>'encounter_key'=v->>'encounter_key','actual independent counter assessment required');
 PERFORM rpg.nonempty(rr.data->>'basis');PERFORM rpg.nonempty(rr.data->>'counters');PERFORM rpg.nonempty(rr.data->>'circumstance');
 other:=tycoon.factor(rr.data->'effective_power');
 skill_ref:=nullif(v->>'skill_id','')::uuid;
 IF skill_ref IS NOT NULL THEN
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.skill_registry WHERE id=skill_ref AND principal=p),'actual registered relevant mastery required');
  rank_value:=greatest(1,tycoon.rank_at(tycoon.work_fixed('learning',tycoon.prior_numerator('learning',skill_ref::text,rev))));
 END IF;
 power_value:=tycoon.attribute_at(stat,rev,t)*rank_value*tycoon.factor(rr.data->'principal_context_factor');
 mode_value:=v->>'mode';
 IF mode_value='decisive_success' THEN
  PERFORM rpg.require(rr.data->'principal_defeats_counters'='true'::jsonb AND rr.data->'opponent_defeats_counters'='false'::jsonb,'actual decisive superiority required');bound_value:=1000000000;
 ELSIF mode_value='decisive_failure' THEN
  PERFORM rpg.require(rr.data->'opponent_defeats_counters'='true'::jsonb AND rr.data->'principal_defeats_counters'='false'::jsonb,'actual decisive counter required');bound_value:=0;
 ELSIF mode_value='uncertain' THEN
  PERFORM rpg.require(rr.data->'principal_defeats_counters'='false'::jsonb AND rr.data->'opponent_defeats_counters'='false'::jsonb AND rr.data->'comparable'='true'::jsonb,'only actual comparable uncertainty rolls');
  bound_value:=greatest(1,least(999999999,div(power_value*1000000000,power_value+other)))::bigint;
 ELSE RAISE EXCEPTION 'unknown conflict mode' USING ERRCODE='22023';END IF;
 FOR alt IN SELECT v->'success' UNION ALL SELECT v->'failure' LOOP
  PERFORM rpg.keys(alt,ARRAY['result','label','symptom','ordinary','opponent_consequence','reserved_choice'],ARRAY['result','label','symptom','ordinary','opponent_consequence','reserved_choice']);
  PERFORM rpg.nonempty(alt->>'result');PERFORM rpg.require(alt->>'opponent_consequence' IN('unharmed','defeated','withdraws','restrained') AND alt->'reserved_choice'='false'::jsonb,'no inferred lethal, surrender or other reserved choice');
  PERFORM rpg.require(tycoon.condition_rank(alt->>'label')>=tycoon.condition_rank(before_state->>'label') AND tycoon.condition_rank(alt->>'label')>=0,'no unsupported healing in conflict');
  IF alt->>'label'=before_state->>'label' THEN PERFORM rpg.require(alt->>'symptom'=before_state->>'symptom' AND alt->'ordinary'=before_state->'ordinary','unchanged condition must preserve symptoms');
  ELSE PERFORM tycoon.condition_new(alt->>'label',alt->>'symptom',(alt->>'ordinary')::boolean);END IF;
  IF alt->>'label'='critical' THEN PERFORM rpg.require(auth->'scopes'?'tycoon.foreseeable_mortal_risk','explicit foreseeable mortal-risk authorization required');END IF;
 END LOOP;
 RETURN jsonb_build_object('threshold',bound_value,'assessment',to_jsonb(rr),'principal_power',power_value::text,'opponent_power',other::text);
END $$;
CREATE FUNCTION tycoon.resolve_conflict(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;v jsonb;q jsonb;roll jsonb;bound_value bigint;ok boolean;outcome_value jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.resolve_conflict');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.conflict_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.conflict_terms(v,p,rev,t,ctx->'authorization');bound_value:=(q->>'threshold')::bigint;
 IF bound_value IN(0,1000000000) THEN ok:=bound_value=1000000000;ELSE roll:=tycoon.day_draw(ctx,f.id,'tycoon.conflict',1000000000);ok:=(roll->>'result')::bigint<bound_value;END IF;
 outcome_value:=CASE WHEN ok THEN v->'success' ELSE v->'failure' END;
 INSERT INTO tycoon.conflict_receipt VALUES(f.id,v->>'encounter_key',p,(v->>'opponent')::uuid,op,rev,t,(v->>'assessment_id')::uuid,bound_value,nullif(roll->>'id','')::uuid,ok,outcome_value,v,q);
 RETURN jsonb_build_object('status','resolved','success',ok,'outcome',outcome_value);
END $$;
CREATE FUNCTION tycoon.conflict_draw_link(op uuid,draw_ref uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.conflict_receipt WHERE operation_id=op AND draw_id=draw_ref)
$$;
CREATE FUNCTION tycoon.conflict_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;c tycoon.conflict_receipt%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;dr rpg.draws%ROWTYPE;ok boolean;outcome_value jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR c IN SELECT * FROM tycoon.conflict_receipt WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=c.id AND type='tycoon.conflict_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=c.tick;
  q:=tycoon.conflict_terms(f.data,p,rev,c.tick,req->'authorization');
  PERFORM rpg.require(c.revision=rev AND c.principal=p AND c.encounter_key=f.data->>'encounter_key' AND c.opponent::text=f.data->>'opponent' AND c.assessment_id::text=f.data->>'assessment_id' AND c.threshold=(q->>'threshold')::bigint AND c.evidence=f.data AND c.assessment_snapshot=q,'conflict precommitted evidence mismatch');
  IF c.threshold IN(0,1000000000) THEN ok:=c.threshold=1000000000;ELSE dr:=tycoon.read_draw(op,c.id,'tycoon.conflict',1000000000,c.draw_id);ok:=dr.result<c.threshold;END IF;
  outcome_value:=CASE WHEN ok THEN f.data->'success' ELSE f.data->'failure' END;
  PERFORM rpg.require(c.success=ok AND c.outcome=outcome_value,'exact selected conflict outcome mismatch');
  IF tycoon.condition_rank(outcome_value->>'label')>tycoon.condition_rank(tycoon.condition_at(rev)->>'label') THEN
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.condition_step s WHERE s.operation_id=op AND s.kind='conflict' AND s.evidence->>'conflict_id'=c.id::text),'actual conflict injury must settle atomically');
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.conflict_receipt WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.resolve_conflict'),'conflict action coverage');
 RETURN jsonb_build_object('status','ok','conflict',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.conflict_receipt x WHERE operation_id=op)));
END $$;
ALTER TABLE tycoon.conflict_receipt ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.conflict_receipt FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.resolve_conflict','tycoon','tycoon.resolve_conflict(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
