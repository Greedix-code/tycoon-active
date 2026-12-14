-- Phase 9E: actual milestone achievements and common AP/evolution settlement.
-- Wealth and enterprise thresholds intentionally await accepted consolidated financial authority.
CREATE TABLE tycoon.milestone_achievement(
 id uuid PRIMARY KEY,principal uuid NOT NULL REFERENCES rpg.entities(id),family text NOT NULL CHECK(family IN ('C','D','I','K')),
 stable_key text NOT NULL,classification integer NOT NULL CHECK(classification BETWEEN 1 AND 6),source_id uuid NOT NULL REFERENCES rpg.events(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,ap numeric NOT NULL CHECK(ap>0),
 evidence jsonb NOT NULL,UNIQUE(principal,family,stable_key),UNIQUE(family,source_id)
);
CREATE INDEX milestone_op ON tycoon.milestone_achievement(operation_id);
CREATE INDEX milestone_revision ON tycoon.milestone_achievement(revision);
CREATE FUNCTION tycoon.milestone_terms(family_value text,classification integer) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(family_value IN ('C','D','I','K') AND classification BETWEEN 1 AND 6,'unknown achievement terms');
 RETURN tycoon.achievement_terms(classification+2);
END $$;
CREATE FUNCTION tycoon.ap_total(through_revision bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT sum(ap) FROM tycoon.mastery_achievement WHERE revision<=through_revision),0)+coalesce((SELECT sum(ap) FROM tycoon.milestone_achievement WHERE revision<=through_revision),0)
$$;
CREATE FUNCTION tycoon.settle_evolution(ctx jsonb,p uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE total numeric; stage_value integer; terms jsonb; grant_ref uuid; n integer; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint;
BEGIN
 total:=tycoon.ap_total(rev);
 SELECT coalesce(max(stage),1)+1 INTO stage_value FROM tycoon.evolution_grant;
 LOOP
  terms:=tycoon.evolution_terms(stage_value);EXIT WHEN total<(terms->>'threshold')::numeric;
  grant_ref:=tycoon.id_for(p,'evolution:'||stage_value);
  INSERT INTO tycoon.evolution_grant VALUES(stage_value,grant_ref,(terms->>'threshold')::numeric,terms->>'package',(terms->>'frontier')::integer,op,rev);
  FOR n IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.issue(ctx,p,'evolution',grant_ref,n,terms->>'class'); END LOOP;
  stage_value:=stage_value+1;
 END LOOP;
END $$;
CREATE FUNCTION tycoon.milestone_realm_terms(realm_value integer) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(realm_value>=1,'actual major realm required');
 RETURN CASE WHEN realm_value>10 THEN 6 ELSE (ARRAY[1,2,3,3,4,4,5,5,6,6])[realm_value] END;
END $$;
CREATE FUNCTION tycoon.milestone_insert(ctx jsonb,p uuid,family_value text,key_value text,classification_value integer,source_ref uuid,evidence_value jsonb) RETURNS uuid
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE grant_ref uuid:=tycoon.id_for(p,'achievement:'||family_value||':'||key_value);terms jsonb;idx integer;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 terms:=tycoon.milestone_terms(family_value,classification_value);
 INSERT INTO tycoon.milestone_achievement VALUES(grant_ref,p,family_value,key_value,classification_value,source_ref,op,rev,t,(terms->>'ap')::numeric,evidence_value);
 FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.issue(ctx,p,'milestone_achievement',grant_ref,idx,terms->>'class'); END LOOP;
 PERFORM tycoon.settle_evolution(ctx,p);
 RETURN grant_ref;
END $$;
CREATE FUNCTION tycoon.realm_achievement(ctx jsonb,source_ref uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c tycoon.cultivation_step%ROWTYPE;r integer;
BEGIN
 SELECT * INTO STRICT c FROM tycoon.cultivation_step WHERE source_id=source_ref AND operation_id=(ctx->>'request_id')::uuid;
 r:=(c.after_state->>'realm')::integer;
 IF r>(c.before_state->>'realm')::integer THEN
  PERFORM rpg.require(r=(c.before_state->>'realm')::integer+1,'unaccounted crossed major realm');
  PERFORM tycoon.milestone_insert(ctx,c.principal,'C',r::text,tycoon.milestone_realm_terms(r),source_ref,jsonb_build_object('realm',r,'transition',source_ref));
 END IF;
END $$;
-- Qualitative scope is an actual trusted GM fact; independence/identity and reward terms are machine checked.
-- D: distinct registered world entity. I: actual independent issuer and distinct recognition. K: distinct original invention.
CREATE FUNCTION tycoon.qualitative_milestone(f rpg.events,p uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE v jsonb:=f.data; family_value text:=v->>'family'; subject_ref uuid;issuer_ref uuid;key_value text;classification_value integer; e rpg.entities%ROWTYPE;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','family','subject_id','issuer_id','standing_key','classification','basis','original'],ARRAY['principal','family','subject_id','issuer_id','standing_key','classification','basis','original']);
 PERFORM rpg.nonempty(v->>'basis');PERFORM rpg.require(v->>'principal'=p::text,'achievement belongs to actual principal');
 subject_ref:=(v->>'subject_id')::uuid;issuer_ref:=nullif(v->>'issuer_id','')::uuid;
 SELECT * INTO STRICT e FROM rpg.entities WHERE id=subject_ref AND NOT archived;
 IF family_value='D' THEN
  PERFORM rpg.require(e.type='tycoon.world_site' AND issuer_ref IS NULL AND v->>'standing_key'='' AND v->'original'='true'::jsonb,'actual distinct established world required');
  classification_value:=CASE v->>'classification' WHEN 'inhabited' THEN 3 WHEN 'higher_law' THEN 4 WHEN 'new_reality' THEN 5 END;
  key_value:=subject_ref::text;
 ELSIF family_value='I' THEN
  PERFORM rpg.require(subject_ref=p AND issuer_ref IS NOT NULL AND issuer_ref<>p AND NOT tycoon.is_controlled(issuer_ref,p) AND EXISTS(SELECT 1 FROM rpg.entities x WHERE id=issuer_ref AND type IN ('tycoon.organization','tycoon.counterparty') AND NOT archived) AND v->'original'='true'::jsonb,'actual independent recognition required');
  PERFORM rpg.nonempty(v->>'standing_key');
  classification_value:=CASE v->>'classification' WHEN 'local' THEN 1 WHEN 'regional' THEN 2 WHEN 'national' THEN 3 WHEN 'multiversal' THEN 5 END;
  key_value:=issuer_ref::text||':'||(v->>'standing_key');
 ELSIF family_value='K' THEN
  PERFORM rpg.require(e.type='tycoon.invention' AND issuer_ref IS NULL AND v->>'standing_key'='' AND v->'original'='true'::jsonb,'actual distinct original creation required, not received blueprint');
  classification_value:=CASE v->>'classification' WHEN 'local_innovation' THEN 2 WHEN 'industry_or_realm' THEN 3 WHEN 'regional_novelty' THEN 4 WHEN 'civilization_principle' THEN 5 WHEN 'foundational_law' THEN 6 END;
  key_value:=subject_ref::text;
 ELSE RAISE EXCEPTION 'unsupported qualitative achievement family' USING ERRCODE='22023'; END IF;
 PERFORM rpg.require(classification_value IS NOT NULL,'unsupported actual achievement classification');
 RETURN jsonb_build_object('family',family_value,'key',key_value,'classification',classification_value);
END $$;
CREATE FUNCTION tycoon.achievement(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; p uuid;v jsonb;ref uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.achievement');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.milestone_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=tycoon.qualitative_milestone(f,p);
 ref:=tycoon.milestone_insert(ctx,p,v->>'family',v->>'key',(v->>'classification')::integer,f.id,f.data);
 RETURN jsonb_build_object('status','settled','achievement_id',ref);
END $$;
CREATE FUNCTION tycoon.milestone_credit_count(op uuid) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT count(*)::integer FROM tycoon.entitlement WHERE operation_id=op AND source_kind='milestone_achievement'
$$;
CREATE FUNCTION tycoon.milestone_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;m tycoon.milestone_achievement%ROWTYPE;c tycoon.cultivation_step%ROWTYPE;f rpg.events%ROWTYPE;v jsonb;terms jsonb;r integer;idx integer;expected integer:=0;qual_count integer:=0;req jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.progress_origin;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR m IN SELECT * FROM tycoon.milestone_achievement WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=m.source_id AND visibility='private' AND operation_id=op AND revision=rev AND tick=m.tick;
  IF m.family='C' THEN
   SELECT * INTO STRICT c FROM tycoon.cultivation_step WHERE source_id=m.source_id AND operation_id=op;
   r:=(c.after_state->>'realm')::integer;
   PERFORM rpg.require(r=(c.before_state->>'realm')::integer+1 AND m.stable_key=r::text AND m.classification=tycoon.milestone_realm_terms(r) AND m.evidence=jsonb_build_object('realm',r,'transition',m.source_id),'actual realm achievement mismatch');
  ELSE
   PERFORM rpg.require(f.type='tycoon.milestone_fact','qualitative source type mismatch');v:=tycoon.qualitative_milestone(f,p);
   PERFORM rpg.require(m.family=v->>'family' AND m.stable_key=v->>'key' AND m.classification=(v->>'classification')::integer AND m.evidence=f.data,'qualitative achievement mismatch');
   qual_count:=qual_count+1;
  END IF;
  terms:=tycoon.milestone_terms(m.family,m.classification);
  PERFORM rpg.require(m.id=tycoon.id_for(p,'achievement:'||m.family||':'||m.stable_key) AND m.principal=p AND m.revision=rev AND m.ap=(terms->>'ap')::numeric,'milestone identity/AP mismatch');
  FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'milestone_achievement',m.id,idx,terms->>'class',m.tick);expected:=expected+1; END LOOP;
 END LOOP;
 PERFORM rpg.require(expected=tycoon.milestone_credit_count(op) AND qual_count=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.achievement'),'milestone coverage mismatch');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step x WHERE x.operation_id=op AND (x.after_state->>'realm')::integer>(x.before_state->>'realm')::integer AND NOT EXISTS(SELECT 1 FROM tycoon.milestone_achievement a WHERE a.source_id=x.source_id AND a.family='C' AND a.operation_id=op)),'missing automatic realm achievement');
 RETURN jsonb_build_object('status','ok','milestones',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.milestone_achievement x WHERE operation_id=op)));
END $$;
ALTER TABLE tycoon.milestone_achievement ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.milestone_achievement FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.achievement','tycoon','tycoon.achievement(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
