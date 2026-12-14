-- Genuine draws only. Existing ordinary entitlements used in chronological order; unused grants remain pending.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.origin);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;
 g tycoon.reward_grant%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;st tycoon.material_stock%ROWTYPE;
 credit uuid;rid uuid;fid uuid;did uuid;q jsonb;receipt jsonb;effects jsonb;map jsonb;checks integer:=0;draw_count integer:=0;methods integer:=0;multi integer:=0;n integer;before_remaining integer;first_rev bigint;report jsonb;activation_row tycoon.reward_activation%ROWTYPE;before_state jsonb;after_state jsonb;threshold numeric;gain numeric;assimilated integer:=0;
 sc text[]:=ARRAY['record.create','event.emit','tycoon.deliver'];act text[]:=ARRAY['event.emit','tycoon.activate'];
BEGIN
 PERFORM rpg.require(tycoon.portion_count('R5-1-A')=3 AND tycoon.portion_count('R5-2-A')=5 AND tycoon.portion_count('R5-3-A')=3 AND tycoon.portion_count('R5-3-B')=1 AND (tycoon.reward_method_terms('R1-1-A')->>'efficiency')='3' AND (tycoon.reward_method_terms('R1-2-B')->>'capacity')='2' AND (tycoon.reward_method_terms('R1-5-A')->>'max_realm')='13','exact static portion and numerical method boundaries');checks:=checks+1;
 PERFORM rpg.require((SELECT count(*) FROM jsonb_array_elements((SELECT doc->'entries' FROM tycoon.catalog)) e WHERE tycoon.qualitative_material(e->>'id'))=8 AND (SELECT count(*) FROM jsonb_array_elements((SELECT doc->'entries' FROM tycoon.catalog)) e WHERE e->>'family'='cultivation' AND split_part(e->>'id','-',2)::integer>=6 AND tycoon.reward_method_terms(e->>'id') IS NOT NULL)=8,'all upper qualitative material and method routes present');
 RAISE NOTICE 'T20 static upper reward routing check passed (8 material, 8 method routes)';
 -- Extend ordinary draws using already-earned credits, never manufacture or choose outcomes.
 WHILE draw_count<100 AND (NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE entry_id IN('R5-2-A','R5-3-A')) OR NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE entry_id LIKE 'R1-%-A') OR NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE entry_id LIKE 'R1-%-B')) LOOP
  SELECT e.id INTO credit FROM tycoon.entitlement e WHERE NOT EXISTS(SELECT 1 FROM tycoon.reward_grant x WHERE x.credit_id=e.id) ORDER BY e.tick,e.id LIMIT 1;
  EXIT WHEN credit IS NULL;
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.draw',jsonb_build_object('credit_id',credit),t)),ARRAY['tycoon.draw'],t));draw_count:=draw_count+1;
 END LOOP;
 FOR g IN SELECT * FROM tycoon.reward_grant x WHERE x.entry_id LIKE 'R1-%' OR x.entry_id IN('R5-2-A','R5-3-A') ORDER BY rarity_index LOOP
  IF g.entry_id LIKE 'R1-%' AND EXISTS(SELECT 1 FROM tycoon.method_comprehension mc WHERE right(mc.entry_id,2)=right(g.entry_id,2)) AND NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd WHERE rd.credit_id=g.credit_id) THEN CONTINUE;END IF;
  IF g.entry_id LIKE 'R5-%' AND multi>0 THEN CONTINUE;END IF;
  did:=tycoon.id_for(g.credit_id,'delivery:1');
  SELECT * INTO d FROM tycoon.reward_delivery WHERE id=did;
  IF NOT FOUND THEN
   rid:=gen_random_uuid();fid:=gen_random_uuid();map:=tycoon.adapter_for(g.entry_id);
   effects:=jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',rid,'type','tycoon.reward_instance','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('credit_id',g.credit_id,'ordinal','1','entry_id',g.entry_id,'adapter',map->>'adapter','description','synthetic actual reward','basis','synthetic genuine grant fulfillment')),t),pg_temp.delivery_fact(fid,g.credit_id,1,g.entry_id,rid,'',t),pg_temp.at_effect('tycoon.deliver',jsonb_build_object('fact_id',fid),t));
   PERFORM pg_temp.checked(pg_temp.time_req(effects,sc,t));
  END IF;
  IF g.entry_id LIKE 'R1-%' THEN
   IF right(g.entry_id,2)='-B' AND NOT EXISTS(SELECT 1 FROM tycoon.method_comprehension mc WHERE mc.delivery_id=did) THEN
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,false,'',t),act,t));checks:=checks+1;
    PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,true,'',t),act,t));
   END IF;
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.method_comprehension mc WHERE mc.delivery_id=did AND mc.terms IS NOT DISTINCT FROM tycoon.reward_method_terms(g.entry_id) AND (mc.terms IS NULL OR EXISTS(SELECT 1 FROM tycoon.cultivation_method cm WHERE cm.id=mc.method_id AND cm.terms=mc.terms))), 'actual comprehension registered exact numerical terms');checks:=checks+1;
   SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_methods(f.id,f.revision,f.context_epoch,f.config_digest,ARRAY[(SELECT method_id FROM tycoon.method_comprehension WHERE delivery_id=did),gen_random_uuid()]);
   PERFORM rpg.require(jsonb_array_length(report->'methods')=1 AND NOT(report?'config_digest') AND position('basis' in report::text)=0,'exact known-method projection');checks:=checks+1;
   methods:=methods+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,true,'',t),act,t));checks:=checks+1;
  ELSE
   SELECT * INTO STRICT st FROM tycoon.material_stock WHERE delivery_id=did;
   first_rev:=(SELECT revision FROM rpg.installation);before_remaining:=tycoon.material_remaining(did,first_rev);
   PERFORM rpg.require(st.portions=tycoon.portion_count(g.entry_id) AND before_remaining>=0 AND before_remaining<=st.portions,'actual initial stock less prior consumed portions');checks:=checks+1;
   FOR n IN 1..before_remaining LOOP
    q:=pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,true,'',t),act,t);receipt:=pg_temp.checked(q);
    PERFORM rpg.require(tycoon.material_remaining(did,(SELECT revision FROM rpg.installation))=before_remaining-n AND rpg.commit(q)=receipt,'actual separate portion consumption and exact retry');checks:=checks+1;
   END LOOP;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.activation_effects(gen_random_uuid(),did,g.entry_id,true,'',t),act,t));checks:=checks+1;
   PERFORM rpg.require(tycoon.material_remaining(did,first_rev)=before_remaining AND (SELECT count(*) FROM tycoon.reward_activation a WHERE a.delivery_id=did)=st.portions AND NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.delivery_id=did AND (SELECT count(*) FROM tycoon.reward_effect e WHERE e.activation_id=a.id)<>jsonb_array_length(tycoon.adapter_for(g.entry_id)->'mechanical_effects')),'historical exact stock and per-portion effect coverage');checks:=checks+1;
   -- Each actual consumed portion has a distinct work activation; apply outstanding work once.
   FOR activation_row IN SELECT a.* FROM tycoon.reward_activation a WHERE a.delivery_id=did AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step cs WHERE cs.reward_activation_id=a.id) ORDER BY a.portion LOOP
    before_state:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t);
    threshold:=tycoon.stage_work_n((before_state->>'realm')::integer);
    SELECT sum(e.value)*12000 INTO gain FROM tycoon.reward_effect e WHERE e.activation_id=activation_row.id AND e.domain='work' AND e.target='cultivation' AND e.operation='add';
    PERFORM rpg.require(gain>0,'actual material work effect required');
    q:=pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',(before_state->>'method_id')::uuid,t,t,0,jsonb_build_object('activation_id',activation_row.id)),ARRAY['event.emit','tycoon.cultivate'],t);
    receipt:=pg_temp.checked(q);after_state:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t);
    PERFORM rpg.require(after_state->>'realm'=before_state->>'realm' AND (after_state->>'work_n')::numeric-(before_state->>'work_n')::numeric+((after_state->>'stage')::numeric-(before_state->>'stage')::numeric)*threshold=gain AND rpg.commit(q)=receipt,'actual portion work fully conserved and exact retry');checks:=checks+1;
    PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'assimilate',(after_state->>'method_id')::uuid,t,t,0,jsonb_build_object('activation_id',activation_row.id)),ARRAY['event.emit','tycoon.cultivate'],t));checks:=checks+1;
    assimilated:=assimilated+1;
   END LOOP;
   PERFORM rpg.require((SELECT count(*) FROM tycoon.cultivation_step cs JOIN tycoon.reward_activation a ON a.id=cs.reward_activation_id WHERE a.delivery_id=did)=st.portions,'all actual portions consumed by cultivation');checks:=checks+1;
   SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_materials(f.id,f.revision,f.context_epoch,f.config_digest,ARRAY[did,gen_random_uuid()]);
   PERFORM rpg.require(jsonb_array_length(report->'materials')=1 AND report#>>'{materials,0,portions_remaining}'='0' AND NOT(report?'config_digest'),'targeted actual material projection');checks:=checks+1;multi:=multi+1;
  END IF;
 END LOOP;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.method_comprehension','SELECT') AND NOT has_table_privilege('candidate_untrusted','tycoon.material_stock','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.comprehend_reward(jsonb,uuid,uuid)','EXECUTE'),'private comprehension/stock authority');checks:=checks+1;
 FOR d IN SELECT rd.* FROM tycoon.reward_delivery rd WHERE tycoon.qualitative_material(rd.entry_id) AND NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.delivery_id=rd.id) LOOP
  BEGIN
   fid:=gen_random_uuid();rid:=gen_random_uuid();did:=d.id;
   q:=pg_temp.time_req(pg_temp.qualitative_effects(fid,did,d.entry_id,p,rid,t),ARRAY['record.create','event.emit','tycoon.activate'],t);
   receipt:=pg_temp.checked(q);
   PERFORM rpg.require(tycoon.material_remaining(did,(SELECT revision FROM rpg.installation))=0 AND EXISTS(SELECT 1 FROM rpg.records WHERE id=rid AND entity_id=p) AND (SELECT count(*) FROM tycoon.reward_effect WHERE activation_id=tycoon.id_for(did,'activation'))=jsonb_array_length(tycoon.adapter_for(d.entry_id)->'mechanical_effects') AND rpg.commit(q)=receipt,'upper material exact stock, outcome and numeric effect');
   RAISE NOTICE 'T20 genuine upper material activation passed';
   RAISE EXCEPTION 'discard upper material fixture' USING ERRCODE='PZ020';
  EXCEPTION WHEN SQLSTATE 'PZ020' THEN NULL;END;
 END LOOP;
 RAISE NOTICE 'candidate comprehension/material checks=% passed; genuine method deliveries reviewed=%; multi-portion stocks exhausted=%; additional genuine draws=%; genuine material work portions assimilated=%',checks,methods,multi,draw_count,assimilated;
END $$;
