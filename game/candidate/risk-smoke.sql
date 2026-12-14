-- Actual risk attempts only, through ordinary commit/verify. No seed selection or forced draws.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);anchor timestamp:=(SELECT o.anchor FROM tycoon.origin o);
 rev bigint;f rpg.installation%ROWTYPE;b jsonb;h jsonb;prior uuid;assessment uuid;fid uuid;hid uuid;tr uuid;
 data_value jsonb;details jsonb;q jsonb;receipt jsonb;report jsonb;a tycoon.breakthrough_attempt%ROWTYPE;
 checks integer:=0;successes integer:=0;failures integer:=0;attempts integer:=0;before_draws bigint;duration bigint;
 sc text[]:=ARRAY['event.emit','tycoon.cultivate','tycoon.condition_record','tycoon.major_breakthrough','tycoon.premature_risk'];bare text[]:=ARRAY['event.emit','tycoon.cultivate'];
BEGIN
 WHILE attempts<8 AND (successes=0 OR failures=0) LOOP
  SELECT * INTO STRICT f FROM rpg.installation;t:=f.tick;rev:=f.revision+1;
  b:=tycoon.cultivation_at(rev,t);h:=tycoon.condition_at(rev);
  SELECT id INTO prior FROM tycoon.condition_step ORDER BY revision DESC LIMIT 1;
  PERFORM rpg.require(h->>'label'='healthy','synthetic actual healthy state before attempt');
  -- A genuinely scoped method, actual progress and nonzero insight/stability are required.
  assessment:=gen_random_uuid();fid:=gen_random_uuid();hid:=gen_random_uuid();
  data_value:=jsonb_build_object('state_digest',rpg.digest(b),'condition_digest',rpg.digest(h),'method_id',b->>'method_id','realm',b->>'realm','disclosed_tick',t::text,'insight','0.5','stability','0.5','scope','1','deficiency','synthetic incomplete insight and stability','failure_symptom','synthetic repairable breakthrough injury','basis','synthetic disclosed readiness and possible injury');
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(assessment,'tycoon.risk_assessment',p,data_value)),t),ARRAY['record.create'],t));
  SELECT * INTO STRICT f FROM rpg.installation;
  report:=tycoon.read_risk(f.id,f.revision,f.context_epoch,f.config_digest,assessment);
  PERFORM rpg.require((report->>'success_threshold')::bigint BETWEEN 1 AND 500000000 AND report#>>'{failure_condition,label}'='injured' AND report->'requires_explicit_authorization'='true'::jsonb AND NOT(report?'assessment_snapshot'),'actual disclosed bounded risk and consequence');checks:=checks+1;
  details:=jsonb_build_object('consent',true,'assessment_id',assessment);
  q:=pg_temp.time_req(pg_temp.cult_effects(fid,p,'risk_breakthrough',(b->>'method_id')::uuid,t,t,0,details)||pg_temp.health_effect(hid,p,'risk',prior,'injured','synthetic repairable breakthrough injury',false,t,t,'','',fid::text),sc,t);
  IF attempts=0 THEN
   PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.patch',jsonb_build_object('id',assessment,'expected_revision',(SELECT revision::text FROM rpg.records WHERE id=assessment),'set','{"insight":"1"}'::jsonb),t)),ARRAY['record.patch'],t));checks:=checks+1;
   PERFORM rpg.require((report->>'success_work_consumed_n')::numeric=CASE WHEN b->>'stage'='10' THEN 0 ELSE (b->>'work_n')::numeric END AND report->>'work_denominator'='12000' AND report->'failure_preserves_cultivation'='true'::jsonb,'actual disclosed work consequence');checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(fid,p,'risk_breakthrough',(b->>'method_id')::uuid,t,t,0,details)||pg_temp.health_effect(hid,p,'risk',prior,'injured','synthetic repairable breakthrough injury',false,t,t,'','',fid::text),bare||ARRAY['tycoon.condition_record','tycoon.major_breakthrough'],t));checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(fid,p,'risk_breakthrough',(b->>'method_id')::uuid,t,t,0,details||'{"consent":false}')||pg_temp.health_effect(hid,p,'risk',prior,'injured','synthetic repairable breakthrough injury',false,t,t,'','',fid::text),sc,t));checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(fid,p,'risk_breakthrough',(b->>'method_id')::uuid,t,t,0,details),sc,t));checks:=checks+1;
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(fid,p,'risk_breakthrough',(b->>'method_id')::uuid,t,t,0,details)||pg_temp.health_effect(hid,p,'risk',prior,'injured','synthetic substituted consequence',false,t,t,'','',fid::text),sc,t));checks:=checks+1;
  END IF;
  SELECT count(*) INTO before_draws FROM rpg.draws;
  receipt:=pg_temp.checked(q);attempts:=attempts+1;
  SELECT * INTO STRICT a FROM tycoon.breakthrough_attempt WHERE source_id=fid;
  PERFORM rpg.require((SELECT count(*) FROM rpg.draws)=before_draws+1 AND a.threshold=(report->>'success_threshold')::bigint AND a.before_state=b AND a.condition_before=h AND a.after_state=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t) AND a.condition_after=tycoon.condition_at((SELECT revision+1 FROM rpg.installation)) AND rpg.commit(q)=receipt,'actual risk draw exact disclosed outcome and replay');checks:=checks+1;
  IF a.success THEN
   successes:=successes+1;
   PERFORM rpg.require((a.after_state->>'realm')::integer=(b->>'realm')::integer+1 AND a.after_state->>'stage'='1' AND a.after_state->'foundation'=b->'foundation' AND a.after_state->>'qi_n'=b->>'qi_n' AND a.condition_after=h AND EXISTS(SELECT 1 FROM tycoon.milestone_achievement ma WHERE ma.family='C' AND ma.source_id=fid),'successful early advance preserves Qi and foundation, actual milestone');checks:=checks+1;
  ELSE
   failures:=failures+1;
   PERFORM rpg.require(a.after_state=b AND a.condition_after->>'label'='injured' AND NOT EXISTS(SELECT 1 FROM tycoon.milestone_achievement ma WHERE ma.source_id=fid),'failed attempt preserves cultivation, actual disclosed injury, no realm achievement');checks:=checks+1;
  END IF;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'risk_breakthrough',(b->>'method_id')::uuid,t,t,0,details),sc,t));checks:=checks+1;
  -- Legitimate recovery and further practice, not rerolls of a completed attempt.
  IF NOT a.success THEN
   tr:=gen_random_uuid();
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(tr,'tycoon.treatment',p,jsonb_build_object('condition_id',hid,'symptom','synthetic repairable breakthrough injury','adequate',true,'basis','synthetic actual treatment'))),t),ARRAY['record.create'],t));
   duration:=ceil(2880*100/tycoon.attribute_at('CON',(SELECT revision+1 FROM rpg.installation),t))::bigint;
   PERFORM rpg.require(tycoon.day_index(anchor,t)=tycoon.day_index(anchor,t+duration),'synthetic injury recovery within current day');
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.health_effect(gen_random_uuid(),p,'rest',hid,'injured','synthetic repairable breakthrough injury',false,t,t+duration,tr::text),ARRAY['event.emit','tycoon.condition_record','time.advance'],t+duration));t:=t+duration;
   PERFORM rpg.require(tycoon.condition_at((SELECT revision+1 FROM rpg.installation))->>'label'='healthy','actual recoverable risk consequence');checks:=checks+1;
  END IF;
  IF successes=0 OR failures=0 THEN
   b:=tycoon.cultivation_at((SELECT revision+1 FROM rpg.installation),t);
   PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.cult_effects(gen_random_uuid(),p,'practice',(b->>'method_id')::uuid,t,t+1,1,'{"density":"1","mode":"active"}'),ARRAY['event.emit','tycoon.cultivate','time.advance'],t+1));t:=t+1;
  END IF;
 END LOOP;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.breakthrough_attempt','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.risk_prepare(jsonb,uuid,jsonb)','EXECUTE'),'private risk authority');checks:=checks+1;
 RAISE NOTICE 'candidate breakthrough risk checks=% passed; genuine attempts=%; successes=%; failures=%; report bytes=%',checks,attempts,successes,failures,octet_length(report::text);
END $$;
