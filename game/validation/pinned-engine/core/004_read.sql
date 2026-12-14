-- Read-only GM and player-safe projections; no RNG consumption or clock advancement.
CREATE FUNCTION rpg.load(i uuid,record_ids uuid[] DEFAULT '{}',through_tick bigint DEFAULT NULL,limit_tasks integer DEFAULT 50) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; cap bigint;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i;
 cap:=coalesce(through_tick,f.tick);
 PERFORM rpg.require(cap>=f.tick AND limit_tasks BETWEEN 1 AND 200 AND cardinality(record_ids)<=200,'invalid retrieval scope');
 RETURN jsonb_build_object('installation_id',f.id,'interface_version',f.interface_version,'core_version',f.core_version,'revision',f.revision::text,'context_epoch',f.context_epoch::text,'tick',f.tick::text,'lifecycle',f.lifecycle,'config_digest',f.config_digest,'canon_version',f.canon_version,
 'pending',(SELECT coalesce(jsonb_agg(receipt),'[]') FROM rpg.operations WHERE status='pending'),
 'records',(SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY id),'[]') FROM rpg.records r WHERE id=ANY(record_ids)),
 'due_tasks',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY due_tick,priority,id),'[]') FROM (SELECT * FROM rpg.tasks WHERE status='scheduled' AND due_tick<=cap ORDER BY due_tick,priority,id LIMIT limit_tasks)t),
 'due_count',(SELECT count(*) FROM rpg.tasks WHERE status='scheduled' AND due_tick<=cap),
 'next_due_tick',(SELECT min(due_tick)::text FROM rpg.tasks WHERE status='scheduled'),
 'modules',f.config->'modules');
END $$;
CREATE FUNCTION rpg.advance(i uuid,rev bigint,epoch bigint,config_hash text,through_tick bigint,scopes text[],mandates text[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; boundary jsonb;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i;
 PERFORM rpg.require(f.revision=rev AND f.context_epoch=epoch AND f.config_digest=config_hash AND f.lifecycle IN ('active','testing') AND through_tick>=f.tick AND (through_tick=f.tick OR 'time.advance'=ANY(scopes)) AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending'),'invalid advance context');
 SELECT to_jsonb(t) INTO boundary FROM rpg.tasks t WHERE t.status='scheduled' AND t.due_tick<=through_tick AND (t.mode='gm' OR NOT('task.run'=ANY(scopes)) OR NOT(t.action=ANY(scopes)) OR NOT(t.mandate=ANY(mandates)) OR EXISTS(SELECT 1 FROM unnest(t.dependencies) AS dep(dep_id) LEFT JOIN rpg.tasks d ON d.id=dep.dep_id WHERE d.status IS DISTINCT FROM 'resolved')) ORDER BY t.due_tick,t.priority,t.id LIMIT 1;
 RETURN jsonb_build_object('status','plan_only','requested_tick',through_tick::text,'earliest_review_tick',coalesce(boundary->>'due_tick',through_tick::text),'boundary',boundary,'due',(rpg.load(i,'{}',through_tick,200))->'due_tasks','note','Conservative plan; actual execution revalidates dependencies and authority.');
END $$;
CREATE FUNCTION rpg.inspect(i uuid,op uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE o rpg.operations%ROWTYPE;
BEGIN
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.installation WHERE id=i),'wrong installation');
 SELECT * INTO o FROM rpg.operations WHERE id=op;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found','request_id',op); END IF;
 RETURN jsonb_build_object('status',o.status,'request_hash',o.request_hash,'request',o.request,'receipt',o.receipt);
END $$;
CREATE FUNCTION rpg.verify(i uuid,op uuid,expected_hash text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; o rpg.operations%ROWTYPE; x jsonb; k text; rid uuid; actual jsonb; ok boolean:=true; checks jsonb:='{}'; m record; v jsonb;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i;
 SELECT * INTO STRICT o FROM rpg.operations WHERE id=op;
 PERFORM rpg.require(o.request_hash=expected_hash AND o.request_hash=rpg.digest(o.request),'request hash mismatch');
 IF o.status<>'committed' THEN RETURN jsonb_build_object('status',o.status,'request_id',op,'hash_match',true); END IF;
 ok:=o.receipt->>'effect_hash'=rpg.digest(o.receipt->'effects')
  AND o.committed_revision=(o.receipt->>'revision')::bigint
  AND EXISTS(SELECT 1 FROM rpg.events e WHERE e.id=op AND e.operation_id=op AND e.revision=o.committed_revision AND e.type='core.turn' AND e.data->>'request_hash'=expected_hash AND e.tick=(o.receipt->>'tick')::bigint);
 IF f.revision<>o.committed_revision OR f.context_epoch IS DISTINCT FROM (o.receipt->>'context_epoch')::bigint THEN
  RETURN jsonb_build_object('status',CASE WHEN ok THEN 'historical_receipt' ELSE 'mismatch' END,'request_id',op,'committed_revision',o.committed_revision::text,'current_revision',f.revision::text,'note','Current records may have changed; no current-state equivalence asserted.');
 END IF;
 FOR x IN SELECT DISTINCT ON (value->>'kind',value->>'id') value FROM jsonb_array_elements(o.receipt->'effects') WITH ORDINALITY e(value,ord) WHERE value->>'kind' IN ('entity','record','task','draw','event') ORDER BY value->>'kind',value->>'id',ord DESC LOOP
  k:=x->>'kind'; rid:=(x->>'id')::uuid;
  IF k='entity' THEN SELECT to_jsonb(e) INTO actual FROM rpg.entities e WHERE id=rid;
  ELSIF k='record' THEN SELECT to_jsonb(r) INTO actual FROM rpg.records r WHERE id=rid;
  ELSIF k='task' THEN SELECT to_jsonb(t) INTO actual FROM rpg.tasks t WHERE id=rid;
  ELSIF k='draw' THEN
   SELECT jsonb_build_object('kind','draw','id',d.id,'stream',d.stream,'index',d.draw_index::text,'result',d.result::text,'upper_bound',d.upper_bound::text,'attempts',d.attempts) INTO actual FROM rpg.draws d WHERE id=rid AND operation_id=op;
   ok:=ok AND actual IS NOT DISTINCT FROM x; CONTINUE;
  ELSE
   SELECT to_jsonb(e) INTO actual FROM rpg.events e WHERE id=rid AND operation_id=op AND revision=o.committed_revision;
   ok:=ok AND actual IS NOT DISTINCT FROM x->'state'; CONTINUE;
  END IF;
  ok:=ok AND actual IS NOT DISTINCT FROM x->'state';
 END LOOP;
 ok:=ok AND NOT EXISTS(SELECT 1 FROM rpg.streams s WHERE s.next_index<>(SELECT count(*) FROM rpg.draws d WHERE d.stream=s.name) OR (s.next_index>0 AND s.next_index-1 IS DISTINCT FROM (SELECT max(draw_index) FROM rpg.draws d WHERE d.stream=s.name)));
 FOR m IN SELECT x.name,x.verifier FROM rpg.modules x WHERE f.config->'modules'?x.name ORDER BY x.name LOOP
  v:=rpg.call_module(m.verifier::regprocedure,jsonb_build_object('installation_id',i,'revision',f.revision::text,'config_digest',f.config_digest),jsonb_build_object('request_id',op));
  checks:=checks||jsonb_build_object(m.name,v);
  ok:=ok AND v IS NOT DISTINCT FROM o.receipt->'module_checks'->m.name AND v->>'status'='ok';
 END LOOP;
 ok:=ok AND f.tick=(o.receipt->>'tick')::bigint AND f.config_digest=o.receipt->>'config_digest';
 RETURN jsonb_build_object('status',CASE WHEN ok IS TRUE THEN 'verified' ELSE 'mismatch' END,'request_id',op,'revision',f.revision::text,'tick',f.tick::text,'effect_hash',o.receipt->>'effect_hash','module_checks',checks);
END $$;
CREATE FUNCTION rpg.player_view(i uuid,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i;
 PERFORM rpg.require(cardinality(ids)<=200,'projection too large');
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,
 'records',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',r.id,'type',r.type,'data',(SELECT coalesce(jsonb_object_agg(k,r.data->k),'{}') FROM unnest(rpg.text_array(coalesce(t.spec->'player_fields','[]'))) k WHERE r.data?k)) ORDER BY r.id),'[]')
 FROM rpg.records r JOIN rpg.types t ON t.kind='record' AND t.name=r.type
 WHERE r.id=ANY(ids) AND r.visibility='player' AND NOT r.archived AND (r.entity_id IS NULL OR EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=r.entity_id AND e.visibility='player' AND NOT e.archived))));
END $$;
-- A compact GM-only historical export. The game pack supplies relevant record IDs.
CREATE FUNCTION rpg.continuity(i uuid,ids uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i;
 RETURN jsonb_build_object('scope','historical_gm_snapshot_not_authority','format_version',1,'context',rpg.load(i,ids,NULL,50),
 'counts',jsonb_build_object('entities',(SELECT count(*) FROM rpg.entities),'records',(SELECT count(*) FROM rpg.records),'events',(SELECT count(*) FROM rpg.events),'committed',(SELECT count(*) FROM rpg.operations WHERE status='committed'),'scheduled',(SELECT count(*) FROM rpg.tasks WHERE status='scheduled')),
 'last_committed',(SELECT jsonb_build_object('request_id',id,'request_hash',request_hash,'revision',committed_revision::text) FROM rpg.operations WHERE status='committed' ORDER BY committed_revision DESC LIMIT 1));
END $$;
-- External capture/restore is not performed by this function. Store evidence only after independent verification.
CREATE FUNCTION rpg.record_checkpoint(i uuid,checkpoint_id uuid,expected_revision bigint,evidence jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; c rpg.checkpoints%ROWTYPE;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i FOR UPDATE;
 SELECT * INTO c FROM rpg.checkpoints WHERE id=checkpoint_id;
 IF FOUND THEN
  PERFORM rpg.require(c.installation_id=i AND c.revision=expected_revision AND c.evidence=evidence,'checkpoint identity conflict'); RETURN to_jsonb(c);
 END IF;
 PERFORM rpg.keys(evidence,ARRAY['archive_digest','backup_locator','restore_evidence','config_digest','core_version','revision','authorization'],ARRAY['archive_digest','backup_locator','restore_evidence','config_digest','core_version','revision','authorization']);
 PERFORM rpg.require(f.revision=expected_revision AND rpg.uint(evidence->'revision')=f.revision AND evidence->>'config_digest'=f.config_digest AND evidence->>'core_version'=f.core_version AND evidence->>'archive_digest'~'^[a-f0-9]{64}$' AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending'),'checkpoint metadata mismatch');
 PERFORM rpg.nonempty(evidence->>'backup_locator'); PERFORM rpg.nonempty(evidence->>'authorization'); PERFORM rpg.nonempty(evidence->>'restore_evidence');
 INSERT INTO rpg.checkpoints(id,installation_id,revision,tick,config_digest,core_version,evidence) VALUES(checkpoint_id,i,f.revision,f.tick,f.config_digest,f.core_version,evidence) RETURNING * INTO c;
 RETURN to_jsonb(c);
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rpg FROM PUBLIC;
