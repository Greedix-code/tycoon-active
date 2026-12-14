-- Phase 9E: registered independent-world and nonfinancial delegated milestones.
-- The engine owns time/tasks; the campaign module owns immutable plan/outcome evidence.
CREATE TABLE tycoon.world_plan(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),task_id uuid NOT NULL UNIQUE REFERENCES rpg.tasks(id),thread_id uuid NOT NULL REFERENCES rpg.records(id),
 actor_id uuid NOT NULL REFERENCES rpg.entities(id),prior_plan uuid UNIQUE REFERENCES tycoon.world_plan(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,created_tick bigint NOT NULL,due_tick bigint NOT NULL,
 plan jsonb NOT NULL,authority jsonb NOT NULL,task_snapshot jsonb NOT NULL,CHECK(due_tick>created_tick)
);
CREATE UNIQUE INDEX world_first_plan ON tycoon.world_plan(thread_id) WHERE prior_plan IS NULL;
CREATE INDEX world_plan_op ON tycoon.world_plan(operation_id);
CREATE TABLE tycoon.world_outcome(
 plan_id uuid PRIMARY KEY REFERENCES tycoon.world_plan(id),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 kind text NOT NULL CHECK(kind IN ('autonomous','decision','canceled')),fact_id uuid UNIQUE REFERENCES rpg.events(id),
 authority jsonb NOT NULL,result jsonb NOT NULL
);
CREATE INDEX world_outcome_op ON tycoon.world_outcome(operation_id);
CREATE TABLE tycoon.world_fortune(
 source_id uuid PRIMARY KEY REFERENCES rpg.events(id),opportunity_key text NOT NULL UNIQUE,operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 revision bigint NOT NULL,tick bigint NOT NULL,luck numeric NOT NULL,draw_id uuid NOT NULL UNIQUE REFERENCES rpg.draws(id),favorable boolean NOT NULL
);
-- Nonfinancial work only. Explicit objective assignment and action scopes, not invented budget limits.
CREATE FUNCTION tycoon.world_mandate(auth jsonb,p uuid,actor uuid,objective_ref uuid,leaf uuid,t bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE rr rpg.records%ROWTYPE;v jsonb;sc jsonb;cur uuid:=leaf;seen uuid[]:='{}';prev_actor uuid:=actor;
 acts text[];accounts text[];reserved text[];prev_acts text[];prev_accounts text[];chain jsonb:='[]';action_value text:='tycoon.world_execute';
BEGIN
 rr:=tycoon.private_record(objective_ref,'tycoon.objective');
 PERFORM rpg.require(rr.entity_id=actor AND rr.data->>'mandate_id'=leaf::text AND leaf IS NOT NULL AND actor<>p AND (auth->'mandates')?(leaf::text),'actual assigned delegated objective required');
 LOOP
  PERFORM rpg.require(NOT cur=ANY(seen),'cyclic delegated objective authority');seen:=array_append(seen,cur);
  rr:=tycoon.private_record(cur,'tycoon.mandate');v:=rr.data;sc:=v->'scope';
  PERFORM rpg.keys(v,ARRAY['principal','scope','reserved','parent','effective_tick','revoked_tick'],ARRAY['principal','scope','reserved','parent','effective_tick','revoked_tick']);
  PERFORM rpg.keys(sc,ARRAY['actions','accounts','delegator'],ARRAY['actions','accounts','delegator']);
  acts:=rpg.text_array(sc->'actions');accounts:=rpg.text_array(sc->'accounts');reserved:=rpg.text_array(v->'reserved');
  PERFORM rpg.require(v->>'principal'=p::text AND rr.entity_id=prev_actor AND action_value=ANY(acts) AND NOT(action_value=ANY(reserved)) AND NOT(('objective:'||objective_ref)=ANY(reserved)) AND rpg.uint(v->'effective_tick')<=t AND (v->>'revoked_tick'='' OR rpg.uint(v->'revoked_tick')>t),'delegated objective inactive, out of scope or reserved');
  PERFORM rpg.require(prev_acts IS NULL OR (acts@>prev_acts AND accounts@>prev_accounts),'objective subdelegation expansion');
  chain:=chain||jsonb_build_array(jsonb_build_object('id',rr.id,'entity_id',rr.entity_id,'revision',rr.revision,'data',v));
  prev_actor:=(sc->>'delegator')::uuid;prev_acts:=acts;prev_accounts:=accounts;
  IF v->>'parent'='' THEN PERFORM rpg.require(prev_actor=p,'objective root not delegated by principal');EXIT;END IF;
  cur:=(v->>'parent')::uuid;
 END LOOP;
 RETURN jsonb_build_object('principal',p,'actor',actor,'objective_id',objective_ref,'chain',chain);
END $$;
CREATE FUNCTION tycoon.world_authority(v jsonb,auth jsonb,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE p uuid;actor uuid:=(v->>'actor_id')::uuid;thread_ref uuid:=(v->>'thread_id')::uuid;leaf uuid:=nullif(v->>'mandate_id','')::uuid;rr rpg.records%ROWTYPE;
BEGIN
 SELECT principal INTO STRICT p FROM tycoon.authority;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.entities WHERE id=actor AND NOT archived),'actual independent actor required');
 IF v->>'kind'='delegated' THEN
  RETURN tycoon.world_mandate(auth,p,actor,thread_ref,leaf,t);
 END IF;
 rr:=tycoon.private_record(thread_ref,'tycoon.thread');
 PERFORM rpg.require(v->>'kind'='independent' AND actor<>p AND NOT tycoon.is_controlled(actor,p) AND leaf IS NULL AND (auth->'mandates')?('world:'||thread_ref),'independent nonplayer milestone required');
 RETURN jsonb_build_object('actor',actor,'thread_id',thread_ref,'kind','independent');
END $$;
CREATE FUNCTION tycoon.world_plan_validate(v jsonb,t rpg.tasks,created bigint) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE expected_token text;vis text:=v->>'visibility';mode_value text;kind_value text:=v->>'kind';
BEGIN
 PERFORM rpg.keys(v,ARRAY['task_id','thread_id','actor_id','prior_plan','kind','layer','trigger','visibility','mandate_id','due_tick','objective','outcome','next_step','basis'],ARRAY['task_id','thread_id','actor_id','prior_plan','kind','layer','trigger','visibility','mandate_id','due_tick','objective','outcome','next_step','basis']);
 PERFORM rpg.require(kind_value IN ('independent','delegated') AND v->>'layer' IN ('individual','organization','economy','martial','greater') AND v->>'trigger' IN ('scheduled','reactive','emerging','random') AND vis IN ('background','informational','opportunity','immediate'),'invalid world plan class');
 PERFORM rpg.nonempty(v->>'objective');PERFORM rpg.nonempty(v->>'next_step');PERFORM rpg.nonempty(v->>'basis');
 IF vis='immediate' THEN PERFORM rpg.require(v->>'outcome'='','reserved decision may not be predetermined');ELSE PERFORM rpg.nonempty(v->>'outcome');END IF;
 expected_token:=CASE kind_value WHEN 'delegated' THEN v->>'mandate_id' ELSE 'world:'||(v->>'thread_id') END;
 mode_value:=CASE vis WHEN 'immediate' THEN 'gm' ELSE 'module' END;
 PERFORM rpg.require(t.id::text=v->>'task_id' AND t.owner_id::text=v->>'actor_id' AND t.due_tick=rpg.uint(v->'due_tick') AND t.due_tick>created AND t.mandate=expected_token AND t.mode=mode_value AND t.visibility='private' AND
 t.type=CASE kind_value WHEN 'delegated' THEN 'tycoon.objective_milestone' ELSE 'tycoon.world_milestone' END AND
 (mode_value='gm' AND t.action IS NULL OR mode_value='module' AND t.action='tycoon.world_execute'),'world task and plan mismatch');
END $$;
CREATE FUNCTION tycoon.world_register(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;task_row rpg.tasks%ROWTYPE;v jsonb;prev uuid;auth jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.world_register');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.world_plan_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;SELECT * INTO STRICT task_row FROM rpg.tasks WHERE id=(v->>'task_id')::uuid AND status='scheduled' AND revision=rev;
 PERFORM tycoon.world_plan_validate(v,task_row,t);
 PERFORM rpg.require(task_row.data->>'source_id'=f.id::text AND (task_row.mode='gm' OR task_row.arguments=jsonb_build_object('plan_id',f.id)),'world plan/task source binding mismatch');
 prev:=nullif(v->>'prior_plan','')::uuid;
 IF prev IS NOT NULL THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.world_plan x JOIN tycoon.world_outcome y ON y.plan_id=x.id WHERE x.id=prev AND x.thread_id=(v->>'thread_id')::uuid AND y.tick<=t),'prior meaningful milestone not resolved');END IF;
 auth:=tycoon.world_authority(v,ctx->'authorization',t);
 INSERT INTO tycoon.world_plan VALUES(f.id,task_row.id,(v->>'thread_id')::uuid,(v->>'actor_id')::uuid,prev,op,rev,t,task_row.due_tick,v,auth,to_jsonb(task_row));
 RETURN jsonb_build_object('status','scheduled','plan_id',f.id);
END $$;
CREATE FUNCTION tycoon.world_execute(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE x tycoon.world_plan%ROWTYPE;task_row rpg.tasks%ROWTYPE;auth jsonb;res jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.world_execute');PERFORM rpg.keys(d,ARRAY['plan_id'],ARRAY['plan_id']);
 SELECT * INTO STRICT x FROM tycoon.world_plan WHERE id=(d->>'plan_id')::uuid;
 SELECT * INTO STRICT task_row FROM rpg.tasks WHERE id=(ctx->>'task_id')::uuid AND status='scheduled' AND mode='module';
 PERFORM rpg.require(x.task_id=task_row.id AND x.due_tick=t AND x.plan->>'visibility'<>'immediate' AND x.revision<rev,'actual registered due autonomous task required');
 auth:=tycoon.world_authority(x.plan,ctx->'authorization',t);
 res:=jsonb_build_object('status','resolved','plan_id',x.id,'outcome',x.plan->>'outcome','next_step',x.plan->>'next_step');
 INSERT INTO tycoon.world_outcome VALUES(x.id,op,rev,t,'autonomous',NULL,auth,res);
 RETURN res;
END $$;
CREATE FUNCTION tycoon.world_resolve(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;x tycoon.world_plan%ROWTYPE;task_row rpg.tasks%ROWTYPE;v jsonb;auth jsonb;res jsonb;kind_value text;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.world_resolve');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.world_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;PERFORM rpg.keys(v,ARRAY['plan_id','kind','decision','outcome','next_step','basis'],ARRAY['plan_id','kind','decision','outcome','next_step','basis']);
 PERFORM rpg.nonempty(v->>'basis');kind_value:=v->>'kind';
 SELECT * INTO STRICT x FROM tycoon.world_plan WHERE id=(v->>'plan_id')::uuid;
 SELECT * INTO STRICT task_row FROM rpg.tasks WHERE id=x.task_id AND status='scheduled';
 PERFORM rpg.require((ctx#>'{authorization,mandates}')?task_row.mandate,'resolution task authority missing');
 IF kind_value='decision' THEN
  PERFORM rpg.require(x.plan->>'visibility'='immediate' AND task_row.mode='gm' AND t=x.due_tick AND (ctx#>'{authorization,scopes}')?'tycoon.reserved_decision','reserved decision authority required');
  PERFORM rpg.nonempty(v->>'decision');PERFORM rpg.nonempty(v->>'outcome');PERFORM rpg.nonempty(v->>'next_step');
  auth:=tycoon.world_authority(x.plan,ctx->'authorization',t);
  res:=jsonb_build_object('status','resolved','plan_id',x.id,'outcome',v->>'outcome','next_step',v->>'next_step');
 ELSIF kind_value='canceled' THEN
  PERFORM rpg.require((ctx#>'{authorization,scopes}')?'tycoon.world_cancel' AND v->>'decision'='' AND v->>'outcome'='' AND v->>'next_step'='','explicit cancellation, no fabricated completed work');
  auth:=jsonb_build_object('kind','cancellation','mandate',task_row.mandate);
  res:=jsonb_build_object('status','canceled','plan_id',x.id);
 ELSE RAISE EXCEPTION 'unsupported world resolution' USING ERRCODE='22023';END IF;
 INSERT INTO tycoon.world_outcome VALUES(x.id,op,rev,t,kind_value,f.id,auth,res);
 RETURN res;
END $$;
CREATE FUNCTION tycoon.world_fortune_check(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;roll jsonb;l numeric;ok boolean;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.world_fortune_check');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.world_fortune_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 PERFORM rpg.keys(f.data,ARRAY['opportunity_key','basis'],ARRAY['opportunity_key','basis']);PERFORM rpg.nonempty(f.data->>'opportunity_key');PERFORM rpg.nonempty(f.data->>'basis');
 l:=tycoon.luck(t);roll:=tycoon.day_draw(ctx,f.id,'tycoon.world_fortune',1000000000);ok:=(roll->>'result')::bigint<tycoon.binary(15,100,l);
 INSERT INTO tycoon.world_fortune VALUES(f.id,f.data->>'opportunity_key',op,rev,t,l,(roll->>'id')::uuid,ok);
 RETURN jsonb_build_object('status','checked','favorable',ok);
END $$;
CREATE FUNCTION tycoon.world_draw_link(op uuid,draw_ref uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.world_fortune WHERE operation_id=op AND draw_id=draw_ref)
$$;
-- Verify task mutations cannot bypass registered evidence and each resolved task matches an actual persisted outcome.
CREATE FUNCTION tycoon.world_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;wp tycoon.world_plan%ROWTYPE;wo tycoon.world_outcome%ROWTYPE;wf tycoon.world_fortune%ROWTYPE;fr rpg.events%ROWTYPE;tr rpg.tasks%ROWTYPE;dr rpg.draws%ROWTYPE; expected jsonb; auth jsonb;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR wp IN SELECT * FROM tycoon.world_plan WHERE operation_id=op LOOP
  SELECT * INTO STRICT fr FROM rpg.events WHERE id=wp.id AND type='tycoon.world_plan_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=wp.created_tick;
  SELECT * INTO STRICT tr FROM rpg.tasks WHERE id=wp.task_id;
  PERFORM tycoon.world_plan_validate(fr.data,tr,wp.created_tick);
  PERFORM rpg.require(wp.revision=rev AND wp.plan=fr.data AND wp.thread_id::text=fr.data->>'thread_id' AND wp.actor_id::text=fr.data->>'actor_id' AND wp.prior_plan IS NOT DISTINCT FROM nullif(fr.data->>'prior_plan','')::uuid AND wp.due_tick=tr.due_tick AND tr.data->>'source_id'=wp.id::text AND wp.task_snapshot=to_jsonb(tr) AND wp.authority=tycoon.world_authority(fr.data,req->'authorization',wp.created_tick),'world registration verification mismatch');
 END LOOP;
 FOR wo IN SELECT * FROM tycoon.world_outcome WHERE operation_id=op LOOP
  SELECT * INTO STRICT wp FROM tycoon.world_plan WHERE id=wo.plan_id;
  SELECT * INTO STRICT tr FROM rpg.tasks WHERE id=wp.task_id AND revision=rev;
  IF wo.kind='autonomous' THEN
   expected:=jsonb_build_object('status','resolved','plan_id',wp.id,'outcome',wp.plan->>'outcome','next_step',wp.plan->>'next_step');
   PERFORM rpg.require(wo.fact_id IS NULL AND tr.mode='module' AND wo.tick=wp.due_tick,'autonomous outcome identity mismatch');
   auth:=tycoon.world_authority(wp.plan,req->'authorization',wo.tick);
  ELSE
   SELECT * INTO STRICT fr FROM rpg.events WHERE id=wo.fact_id AND type='tycoon.world_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=wo.tick;
   PERFORM rpg.require(fr.data->>'plan_id'=wp.id::text AND fr.data->>'kind'=wo.kind,'world resolution source mismatch');
   IF wo.kind='decision' THEN
    PERFORM rpg.require(tr.mode='gm' AND wp.plan->>'visibility'='immediate' AND wo.tick=wp.due_tick AND req#>'{authorization,scopes}'?'tycoon.reserved_decision','reserved resolution authority mismatch');
    expected:=jsonb_build_object('status','resolved','plan_id',wp.id,'outcome',fr.data->>'outcome','next_step',fr.data->>'next_step');
    auth:=tycoon.world_authority(wp.plan,req->'authorization',wo.tick);
   ELSE
    PERFORM rpg.require(req#>'{authorization,scopes}'?'tycoon.world_cancel' AND fr.data->>'outcome'='' AND fr.data->>'decision'='' AND fr.data->>'next_step'='','cancellation authority mismatch');
    expected:=jsonb_build_object('status','canceled','plan_id',wp.id);
    auth:=jsonb_build_object('kind','cancellation','mandate',tr.mandate);
   END IF;
  END IF;
  PERFORM rpg.require(wo.revision=rev AND wo.authority=auth AND wo.result=expected AND tr.resolution=CASE WHEN wo.kind='autonomous' THEN jsonb_build_object('kind','module','module','tycoon','action','tycoon.world_execute','result',expected) ELSE expected END AND tr.status=expected->>'status','actual world task resolution mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.tasks rt WHERE rt.type IN ('tycoon.world_milestone','tycoon.objective_milestone') AND rt.revision=rev AND
 NOT EXISTS(SELECT 1 FROM tycoon.world_plan pp WHERE pp.task_id=rt.id AND pp.operation_id=op AND rt.status='scheduled') AND
 NOT EXISTS(SELECT 1 FROM tycoon.world_outcome oo JOIN tycoon.world_plan pp ON pp.id=oo.plan_id WHERE pp.task_id=rt.id AND oo.operation_id=op AND rt.status IN ('resolved','canceled'))),'unregistered world task mutation');
 FOR wf IN SELECT * FROM tycoon.world_fortune WHERE operation_id=op LOOP
  SELECT * INTO STRICT fr FROM rpg.events WHERE id=wf.source_id AND type='tycoon.world_fortune_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=wf.tick;
  dr:=tycoon.read_draw(op,wf.source_id,'tycoon.world_fortune',1000000000,wf.draw_id);
  PERFORM rpg.require(wf.revision=rev AND wf.opportunity_key=fr.data->>'opportunity_key' AND wf.luck=tycoon.luck(wf.tick) AND wf.favorable=(dr.result<tycoon.binary(15,100,wf.luck)),'world fortune verification mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.world_plan WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.world_register') AND (SELECT count(*) FROM tycoon.world_fortune WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.world_fortune_check'),'world action coverage mismatch');
 RETURN jsonb_build_object('status','ok','plans',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.world_plan x WHERE operation_id=op)),'outcomes',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.plan_id),'[]') FROM tycoon.world_outcome x WHERE operation_id=op)),'fortune',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.source_id),'[]') FROM tycoon.world_fortune x WHERE operation_id=op)));
END $$;
-- Planner conservatively strips invalid delegated tokens so a revoked mandate becomes a stop, not an unauthorized execution.
CREATE FUNCTION tycoon.world_advance(i uuid,rev bigint,epoch bigint,cfg text,through_tick bigint,scopes text[],mandates text[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;wp record;allowed text[]:=mandates;auth jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);
 FOR wp IN SELECT pp.plan,rt.mandate,rt.due_tick FROM tycoon.world_plan pp JOIN rpg.tasks rt ON rt.id=pp.task_id
 WHERE rt.status='scheduled' AND rt.due_tick<=through_tick AND rt.mandate=ANY(allowed) AND pp.plan->>'kind'='delegated' LOOP
  BEGIN
   auth:=tycoon.world_authority(wp.plan,jsonb_build_object('mandates',to_jsonb(allowed)),wp.due_tick);
  EXCEPTION WHEN SQLSTATE '22023' OR no_data_found THEN allowed:=array_remove(allowed,wp.mandate);
  END;
 END LOOP;
 RETURN rpg.advance(i,rev,epoch,cfg,through_tick,scopes,allowed)||jsonb_build_object('eligible_mandates',to_jsonb(allowed));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['world_plan','world_outcome','world_fortune'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES ('tycoon.world_register','tycoon','tycoon.world_register(jsonb,jsonb)'),('tycoon.world_execute','tycoon','tycoon.world_execute(jsonb,jsonb)'),('tycoon.world_resolve','tycoon','tycoon.world_resolve(jsonb,jsonb)'),('tycoon.world_fortune_check','tycoon','tycoon.world_fortune_check(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
