-- Core turn processor. All writes happen within the caller's single transaction.
CREATE FUNCTION rpg.task_run(t rpg.tasks,ctx jsonb,scopes text[],mandates text[]) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE v jsonb; saved rpg.tasks%ROWTYPE;
BEGIN
 PERFORM rpg.require(t.status='scheduled' AND t.mode='module' AND t.action=ANY(scopes) AND t.mandate=ANY(mandates) AND 'task.run'=ANY(scopes),'task authority missing');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM unnest(t.dependencies) dep LEFT JOIN rpg.tasks d ON d.id=dep WHERE d.status IS DISTINCT FROM 'resolved'),'task dependency unresolved');
 v:=rpg.module_action(t.action,ctx||jsonb_build_object('tick',t.due_tick::text,'task_id',t.id),t.arguments);
 UPDATE rpg.tasks SET status='resolved',revision=(ctx->>'revision')::bigint,resolution=v WHERE id=t.id RETURNING * INTO saved;
 RETURN jsonb_build_object('kind','task','id',t.id,'state',to_jsonb(saved),'module_effect',v);
END $$;
CREATE FUNCTION rpg.drain(through_tick bigint,ctx jsonb,scopes text[],mandates text[],inclusive boolean) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE t rpg.tasks%ROWTYPE; results jsonb:='[]'; cnt integer:=0;
BEGIN
 LOOP
  SELECT * INTO t FROM rpg.tasks WHERE status='scheduled' AND (due_tick<through_tick OR (inclusive AND due_tick=through_tick)) ORDER BY due_tick,priority,id LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('results',results,'boundary',NULL); END IF;
  IF t.mode<>'module' OR NOT('task.run'=ANY(scopes)) OR NOT(t.action=ANY(scopes)) OR NOT(t.mandate=ANY(mandates))
   OR EXISTS(SELECT 1 FROM unnest(t.dependencies) dep LEFT JOIN rpg.tasks d ON d.id=dep WHERE d.status IS DISTINCT FROM 'resolved')
  THEN RETURN jsonb_build_object('results',results,'boundary',to_jsonb(t)); END IF;
  cnt:=cnt+1; PERFORM rpg.require(cnt<=1000,'task batch limit exceeded');
  results:=results||jsonb_build_array(rpg.task_run(t,ctx,scopes,mandates));
 END LOOP;
END $$;
CREATE FUNCTION rpg.execute_effects(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; e jsonb; spec jsonb; a text; vis text; n bigint; goal bigint; ceiling bigint; at_tick bigint; last_tick bigint; scopes text[]; mandates text[]; op uuid; rid uuid; owner uuid;
 ent rpg.entities%ROWTYPE; rec rpg.records%ROWTYPE; task rpg.tasks%ROWTYPE; emitted rpg.events%ROWTYPE; d jsonb; state jsonb; res jsonb:='[]'; ctx jsonb; drain_result jsonb; dependencies uuid[]; boundary jsonb; m record; checks jsonb:='{}';
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=(p->>'installation_id')::uuid FOR UPDATE;
 PERFORM rpg.keys(p,ARRAY['installation_id','interface_version','core_version','request_id','expected_revision','context_epoch','config_digest','authorization','target_tick','effects','stop_at_due'],ARRAY['installation_id','interface_version','core_version','request_id','expected_revision','context_epoch','config_digest','authorization','target_tick','effects']);
 PERFORM rpg.require(p->>'interface_version'='1' AND p->>'core_version'=f.core_version AND p->>'config_digest'=f.config_digest AND rpg.uint(p->'expected_revision')=f.revision AND rpg.uint(p->'context_epoch')=f.context_epoch AND f.lifecycle IN ('active','testing'),'stale or inactive context');
 op:=(p->>'request_id')::uuid; n:=f.revision+1;
 PERFORM rpg.keys(p->'authorization',ARRAY['reference','max_tick','scopes','mandates'],ARRAY['reference','max_tick','scopes']);
 PERFORM rpg.nonempty(p#>>'{authorization,reference}');
 ceiling:=rpg.uint(p#>'{authorization,max_tick}'); goal:=rpg.uint(p->'target_tick'); last_tick:=f.tick;
 PERFORM rpg.require(goal BETWEEN f.tick AND ceiling,'unauthorized time or time regression');
 scopes:=rpg.text_array(p#>'{authorization,scopes}'); mandates:=rpg.text_array(coalesce(p#>'{authorization,mandates}','[]'));
 PERFORM rpg.require(goal=f.tick OR 'time.advance'=ANY(scopes),'time advance not authorized');
 PERFORM rpg.require(jsonb_typeof(p->'effects')='array' AND jsonb_array_length(p->'effects')<=1000,'invalid effect batch');
 IF p?'stop_at_due' THEN PERFORM rpg.require(jsonb_typeof(p->'stop_at_due')='boolean','invalid stop flag'); END IF;
 PERFORM rpg.require(goal>f.tick OR jsonb_array_length(p->'effects')>0 OR coalesce((p->>'stop_at_due')::boolean,false),'empty action');
 ctx:=jsonb_build_object('installation_id',f.id,'request_id',op,'revision',n::text,'config_digest',f.config_digest,'authorization',p->'authorization');
 FOR e IN SELECT value FROM jsonb_array_elements(p->'effects') LOOP
  PERFORM rpg.keys(e,ARRAY['action','tick','args'],ARRAY['action','tick','args']);
  a:=e->>'action'; at_tick:=rpg.uint(e->'tick'); d:=e->'args';
  PERFORM rpg.require(at_tick BETWEEN last_tick AND goal AND a=ANY(scopes) AND jsonb_typeof(d)='object','effect time or scope rejected');
  drain_result:=rpg.drain(at_tick,ctx,scopes,mandates,false);
  PERFORM rpg.require(drain_result->'boundary'='null'::jsonb,'unresolved earlier task');
  res:=res||(drain_result->'results'); last_tick:=at_tick;
  IF a='entity.create' THEN
   PERFORM rpg.keys(d,ARRAY['id','type','label','visibility'],ARRAY['id','type','label','visibility']);
   PERFORM rpg.check_type('entity',d->>'type');
   INSERT INTO rpg.entities(id,type,label,visibility,revision) VALUES((d->>'id')::uuid,d->>'type',d->>'label',d->>'visibility',n) RETURNING * INTO ent;
   state:=jsonb_build_object('kind','entity','id',ent.id,'state',to_jsonb(ent));
  ELSIF a='entity.archive' THEN
   PERFORM rpg.keys(d,ARRAY['id','expected_revision'],ARRAY['id','expected_revision']);
   UPDATE rpg.entities SET archived=true,revision=n WHERE id=(d->>'id')::uuid AND revision=rpg.uint(d->'expected_revision') AND NOT archived RETURNING * INTO ent;
   PERFORM rpg.require(FOUND,'entity conflict');
   PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records WHERE entity_id=ent.id AND NOT archived) AND NOT EXISTS(SELECT 1 FROM rpg.tasks WHERE owner_id=ent.id AND status='scheduled'),'entity has active dependents');
   state:=jsonb_build_object('kind','entity','id',ent.id,'state',to_jsonb(ent));
  ELSIF a='record.create' THEN
   PERFORM rpg.keys(d,ARRAY['id','type','entity_id','schema_version','visibility','data'],ARRAY['id','type','schema_version','visibility','data']);
   spec:=rpg.check_type('record',d->>'type'); owner:=(d->>'entity_id')::uuid;
   PERFORM rpg.require((spec->>'scope'='global' AND owner IS NULL) OR (spec->>'scope'='entity' AND EXISTS(SELECT 1 FROM rpg.entities WHERE id=owner AND NOT archived)),'record scope or owner invalid');
   PERFORM rpg.require(d->>'schema_version'=spec->>'schema_version','record schema mismatch');
   PERFORM rpg.validate_data('record',d->>'type',d->'data');
   INSERT INTO rpg.records(id,entity_id,type,schema_version,visibility,data,revision) VALUES((d->>'id')::uuid,owner,d->>'type',(d->>'schema_version')::integer,d->>'visibility',d->'data',n) RETURNING * INTO rec;
   state:=jsonb_build_object('kind','record','id',rec.id,'state',to_jsonb(rec));
  ELSIF a IN ('record.patch','record.archive') THEN
   IF a='record.patch' THEN
    PERFORM rpg.keys(d,ARRAY['id','expected_revision','set','unset'],ARRAY['id','expected_revision','set']);
    PERFORM rpg.require(jsonb_typeof(d->'set')='object','invalid patch');
   ELSE PERFORM rpg.keys(d,ARRAY['id','expected_revision'],ARRAY['id','expected_revision']); END IF;
   SELECT * INTO STRICT rec FROM rpg.records WHERE id=(d->>'id')::uuid AND NOT archived FOR UPDATE;
   PERFORM rpg.require(rec.revision=rpg.uint(d->'expected_revision'),'record revision conflict');
   IF a='record.patch' THEN
    PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM unnest(rpg.text_array(coalesce(d->'unset','[]'))) k WHERE (d->'set')?k),'overlapping patch fields');
    rec.data:=(rec.data-rpg.text_array(coalesce(d->'unset','[]')))||(d->'set');
    PERFORM rpg.validate_data('record',rec.type,rec.data);
   ELSE rec.archived:=true; END IF;
   UPDATE rpg.records SET data=rec.data,archived=rec.archived,revision=n WHERE id=rec.id RETURNING * INTO rec;
   state:=jsonb_build_object('kind','record','id',rec.id,'state',to_jsonb(rec));
  ELSIF a='event.emit' THEN
   PERFORM rpg.keys(d,ARRAY['id','type','visibility','data'],ARRAY['id','type','visibility','data']);
   PERFORM rpg.validate_data('event',d->>'type',d->'data');
   INSERT INTO rpg.events VALUES((d->>'id')::uuid,op,n,at_tick,d->>'type',d->>'visibility',d->'data') RETURNING * INTO emitted;
   state:=jsonb_build_object('kind','event','id',emitted.id,'state',to_jsonb(emitted));
  ELSIF a='task.create' THEN
   PERFORM rpg.keys(d,ARRAY['id','type','owner_id','due_tick','priority','dependencies','mandate','mode','module_action','arguments','visibility','data'],ARRAY['id','type','due_tick','mandate','mode','visibility','data']);
   PERFORM rpg.validate_data('task',d->>'type',d->'data'); owner:=(d->>'owner_id')::uuid; rid:=(d->>'id')::uuid;
   PERFORM rpg.require(owner IS NULL OR EXISTS(SELECT 1 FROM rpg.entities WHERE id=owner AND NOT archived),'task owner invalid');
   PERFORM rpg.require(rpg.uint(d->'due_tick')>=at_tick AND d->>'mandate'=ANY(mandates),'task time or mandate invalid');
   SELECT coalesce(array_agg(x::uuid),'{}') INTO dependencies FROM unnest(rpg.text_array(coalesce(d->'dependencies','[]'))) x;
   PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM unnest(dependencies) dep LEFT JOIN rpg.tasks t ON t.id=dep WHERE t.id IS NULL OR t.status='canceled' OR t.due_tick>rpg.uint(d->'due_tick')),'invalid task dependency');
   IF d->>'mode'='module' THEN
    PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.handlers h JOIN rpg.modules registered ON registered.name=h.module WHERE h.action=d->>'module_action' AND f.config->'modules'->h.module->>'version'=registered.version),'task handler unavailable');
   END IF;
   INSERT INTO rpg.tasks(id,type,owner_id,due_tick,priority,status,dependencies,mandate,mode,action,arguments,visibility,data,revision)
   VALUES(rid,d->>'type',owner,rpg.uint(d->'due_tick'),coalesce((d->>'priority')::integer,0),'scheduled',dependencies,d->>'mandate',d->>'mode',d->>'module_action',coalesce(d->'arguments','{}'),d->>'visibility',d->'data',n) RETURNING * INTO task;
   state:=jsonb_build_object('kind','task','id',task.id,'state',to_jsonb(task));
  ELSIF a IN ('task.resolve','task.cancel','task.run') THEN
   PERFORM rpg.keys(d,ARRAY['id','expected_revision','resolution'],ARRAY['id','expected_revision']);
   SELECT * INTO STRICT task FROM rpg.tasks WHERE id=(d->>'id')::uuid FOR UPDATE;
   PERFORM rpg.require(task.status='scheduled' AND task.revision=rpg.uint(d->'expected_revision') AND task.mandate=ANY(mandates),'task revision or mandate conflict');
   IF a='task.run' THEN
    PERFORM rpg.require(task.due_tick=at_tick,'task run time mismatch'); state:=rpg.task_run(task,ctx,scopes,mandates);
   ELSE
    IF a='task.resolve' THEN
     PERFORM rpg.require(task.mode='gm' AND task.due_tick=at_tick AND NOT EXISTS(SELECT 1 FROM unnest(task.dependencies) AS dep(dep_id) LEFT JOIN rpg.tasks t ON t.id=dep.dep_id WHERE t.status IS DISTINCT FROM 'resolved'),'task unresolved dependencies or timing');
    ELSE
     PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.tasks WHERE status='scheduled' AND task.id=ANY(rpg.tasks.dependencies)),'cancel dependent tasks first');
    END IF;
    PERFORM rpg.require(jsonb_typeof(d->'resolution')='object' AND d->'resolution'<>'{}'::jsonb,'resolution evidence required');
    UPDATE rpg.tasks SET status=CASE WHEN a='task.resolve' THEN 'resolved' ELSE 'canceled' END,revision=n,resolution=d->'resolution' WHERE id=task.id RETURNING * INTO task;
    state:=jsonb_build_object('kind','task','id',task.id,'state',to_jsonb(task));
   END IF;
  ELSIF a='rng.draw' THEN
   PERFORM rpg.keys(d,ARRAY['id','stream','purpose','upper_bound'],ARRAY['id','stream','purpose','upper_bound']);
   state:=rpg.draw(op,(d->>'id')::uuid,d->>'stream',d->>'purpose',rpg.uint(d->'upper_bound'),f.config_digest);
  ELSE
   state:=rpg.module_action(a,ctx||jsonb_build_object('tick',at_tick::text),d);
  END IF;
  res:=res||jsonb_build_array(state);
 END LOOP;
 drain_result:=rpg.drain(goal,ctx,scopes,mandates,true);
 res:=res||(drain_result->'results'); boundary:=drain_result->'boundary';
 PERFORM rpg.require(boundary='null'::jsonb OR (coalesce((p->>'stop_at_due')::boolean,false) AND (boundary->>'due_tick')::bigint=goal),'unresolved due task; inspect boundary');
 FOR m IN SELECT x.name,x.verifier FROM rpg.modules x WHERE f.config->'modules' ? x.name ORDER BY x.name LOOP
  state:=rpg.call_module(m.verifier::regprocedure,ctx,jsonb_build_object('request_id',op));
  PERFORM rpg.require(state->>'status'='ok','module verification failed: '||m.name); checks:=checks||jsonb_build_object(m.name,state);
 END LOOP;
 INSERT INTO rpg.events VALUES(op,op,n,goal,'core.turn','private',jsonb_build_object('request_hash',rpg.digest(p),'prior_tick',f.tick::text,'effect_count',jsonb_array_length(res)));
 UPDATE rpg.installation SET revision=n,tick=goal WHERE id=f.id AND revision=f.revision;
 PERFORM rpg.require(FOUND,'foundation conflict');
 RETURN jsonb_build_object('status','committed','installation_id',f.id,'request_id',op,'request_hash',rpg.digest(p),'base_revision',f.revision::text,'revision',n::text,'context_epoch',f.context_epoch::text,'prior_tick',f.tick::text,'tick',goal::text,'config_digest',f.config_digest,'effects',res,'effect_hash',rpg.digest(res),'boundary',boundary,'module_checks',checks);
END $$;
-- Request replay is checked before stale revision rejection. Preview/stage validate by rollback of a subtransaction.
CREATE FUNCTION rpg.submit(p jsonb,mode text DEFAULT 'commit') RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; old rpg.operations%ROWTYPE; op uuid; hash text; out_receipt jsonb;
BEGIN
 PERFORM rpg.require(mode IN ('commit','stage','preview','apply'),'invalid submission mode');
 PERFORM rpg.require(jsonb_typeof(p)='object','invalid request');
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=(p->>'installation_id')::uuid FOR UPDATE;
 op:=(p->>'request_id')::uuid; hash:=rpg.digest(p);
 PERFORM rpg.require(op IS NOT NULL,'request ID required');
 SELECT * INTO old FROM rpg.operations WHERE id=op;
 IF FOUND THEN
  PERFORM rpg.require(old.request=p AND old.request_hash=hash,'request ID collision');
  IF mode<>'apply' OR old.status<>'pending' THEN RETURN old.receipt; END IF;
 ELSE
  PERFORM rpg.require(mode<>'apply' AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending'),'pending request conflict');
 END IF;
 IF mode IN ('stage','preview') THEN
  BEGIN
   INSERT INTO rpg.operations(id,request,request_hash,base_revision,status,receipt) VALUES(op,p,hash,rpg.uint(p->'expected_revision'),'pending','{}');
   PERFORM rpg.execute_effects(p);
   RAISE EXCEPTION USING ERRCODE='PZ001',MESSAGE='validated rollback';
  EXCEPTION WHEN SQLSTATE 'PZ001' THEN
   -- No draw result, module result or private state escapes the speculative transaction.
   out_receipt:=jsonb_build_object('status',CASE WHEN mode='stage' THEN 'pending' ELSE 'preview_validated' END,'installation_id',f.id,'request_id',op,'request_hash',hash,'base_revision',f.revision::text,'target_tick',p->>'target_tick','config_digest',f.config_digest);
  END;
  IF mode='stage' THEN
   INSERT INTO rpg.operations(id,request,request_hash,base_revision,status,receipt) VALUES(op,p,hash,f.revision,'pending',out_receipt);
  END IF;
  RETURN out_receipt;
 END IF;
 IF old.id IS NULL THEN
  INSERT INTO rpg.operations(id,request,request_hash,base_revision,status,receipt) VALUES(op,p,hash,rpg.uint(p->'expected_revision'),'pending','{}');
 END IF;
 out_receipt:=rpg.execute_effects(p);
 UPDATE rpg.operations SET status='committed',committed_revision=(out_receipt->>'revision')::bigint,receipt=rpg.operations_receipt(out_receipt) WHERE id=op;
 RETURN out_receipt;
END $$;
-- Placeholder identity routine, kept separate to make stored receipt contract explicit.
CREATE FUNCTION rpg.operations_receipt(p jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$ SELECT p $$;
CREATE FUNCTION rpg.commit(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path=pg_catalog AS $$ SELECT rpg.submit(p,'commit') $$;
CREATE FUNCTION rpg.stage(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path=pg_catalog AS $$ SELECT rpg.submit(p,'stage') $$;
CREATE FUNCTION rpg.resolve(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path=pg_catalog AS $$ SELECT rpg.submit(p,'preview') $$;
CREATE FUNCTION rpg.apply_pending(i uuid,op uuid,expected_hash text) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p jsonb; h text;
BEGIN
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.installation WHERE id=i),'wrong installation');
 SELECT request,request_hash INTO STRICT p,h FROM rpg.operations WHERE id=op;
 PERFORM rpg.require(h=expected_hash,'pending hash mismatch');
 RETURN rpg.submit(p,'apply');
END $$;
CREATE FUNCTION rpg.recover_pending(i uuid,op uuid,expected_hash text,recovery_id uuid,auth text,reason text,replacement jsonb DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; o rpg.operations%ROWTYPE; prev rpg.recovery%ROWTYPE; new_id uuid; new_hash text; status_text text; out_receipt jsonb;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i FOR UPDATE;
 PERFORM rpg.nonempty(auth); PERFORM rpg.nonempty(reason);
 SELECT * INTO STRICT o FROM rpg.operations WHERE id=op;
 IF replacement IS NOT NULL THEN new_id:=(replacement->>'request_id')::uuid; new_hash:=rpg.digest(replacement); END IF;
 SELECT * INTO prev FROM rpg.recovery WHERE id=recovery_id;
 IF FOUND THEN
  PERFORM rpg.require(prev.original_id=op AND prev.old_hash=expected_hash AND prev.authorization_ref=auth AND prev.reason=reason AND prev.replacement_id IS NOT DISTINCT FROM new_id AND prev.new_hash IS NOT DISTINCT FROM new_hash,'recovery ID collision');
  RETURN o.receipt;
 END IF;
 PERFORM rpg.require(o.status='pending' AND o.request_hash=expected_hash,'pending recovery conflict');
 status_text:=CASE WHEN replacement IS NULL THEN 'canceled' ELSE 'superseded' END;
 out_receipt:=o.receipt||jsonb_build_object('status',status_text,'recovery_id',recovery_id,'replacement_id',new_id);
 UPDATE rpg.operations SET status=status_text,receipt=out_receipt WHERE id=op;
 IF replacement IS NOT NULL THEN
  PERFORM rpg.require(new_id IS NOT NULL AND new_id<>op AND replacement->>'installation_id'=i::text AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE id=new_id),'replacement identity conflict');
  PERFORM rpg.stage(replacement);
 END IF;
 INSERT INTO rpg.recovery(id,original_id,replacement_id,reason,authorization_ref,old_hash,new_hash) VALUES(recovery_id,op,new_id,reason,auth,expected_hash,new_hash);
 RETURN out_receipt;
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rpg FROM PUBLIC;
