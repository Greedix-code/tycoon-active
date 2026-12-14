-- Actual generated event entitlements, no forced outcome, seed selection or reroll.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.origin);anchor timestamp:=(SELECT origin.anchor FROM tycoon.origin);t bigint:=(SELECT tick FROM rpg.installation);n bigint;steps integer:=0; o tycoon.offers%ROWTYPE;v jsonb;q jsonb;receipt jsonb;fact_ref uuid;record_ref uuid;source_ref uuid;
 attr text;state_value jsonb;before_value numeric;before_rev bigint;credits bigint;sc text[]:=ARRAY['event.emit','tycoon.resolve_event'];checks integer:=0;actual_cases integer:=0;seen text[]:='{}';
BEGIN
 -- Continue one ordinary synthetic calendar in order, bounded to 240 additional elapsed days.
 -- No chosen rolls. If a type never occurs, keep that coverage limitation visible.
 WHILE (SELECT count(*) FROM tycoon.offers WHERE kind='discovery')<2 OR (SELECT count(*) FROM tycoon.offers WHERE kind='service')<2 OR (SELECT count(*) FROM tycoon.offers WHERE kind='resonance')<1 LOOP
  EXIT WHEN steps>=240;
  n:=(SELECT coalesce(max(day_index),0)+1 FROM tycoon.day_receipt);
  t:=tycoon.day_tick(anchor,n);
  IF extract(day FROM tycoon.date_at(anchor,n))=1 THEN
   PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],t)||jsonb_build_object('stop_at_due',true));
   PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.period','{}',t)),ARRAY['tycoon.period'],t));
  END IF;
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
  steps:=steps+1;
 END LOOP;
 t:=(SELECT tick FROM rpg.installation);
 SELECT id INTO STRICT source_ref FROM rpg.entities e WHERE e.type='tycoon.counterparty' AND NOT e.archived AND NOT tycoon.is_controlled(e.id,p) LIMIT 1;
 PERFORM rpg.require(tycoon.event_terms('discovery',NULL,'fallback')='{"credits":2,"class":"standard","amount":"0"}' AND tycoon.event_terms('service',NULL,'fallback')='{"credits":1,"class":"supreme","amount":"0"}' AND (SELECT count(DISTINCT tycoon.event_terms('resonance',i,'activated')->>'attribute') FROM generate_series(0,7) i)=8,'fixed event terms and all attribute endpoints');checks:=checks+1;
 FOR o IN SELECT * FROM tycoon.offers x WHERE kind IN('discovery','service','resonance') ORDER BY kind,day_id LOOP
  IF o.kind='resonance' THEN
   IF 'resonance'=ANY(seen) THEN CONTINUE;END IF;
   attr:=tycoon.event_terms(o.kind,(SELECT attribute_index FROM tycoon.day_receipt WHERE id=o.day_id),'activated')->>'attribute';
   before_rev:=(SELECT revision FROM rpg.installation);before_value:=tycoon.attribute_at(attr,before_rev+1,t);state_value:=tycoon.cultivation_at(before_rev+1,t);
   v:=jsonb_build_object('offer_id',o.id,'mode','activated','actual_record','','consent',false,'compatible',true,'basis','synthetic actual consent boundary');
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),sc,t));checks:=checks+1;
   v:=v||'{"consent":true}';q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),sc,t);receipt:=pg_temp.checked(q);
   PERFORM rpg.require(tycoon.attribute_at(attr,before_rev+2,t)=before_value+10*tycoon.effect_total('modifier',attr,'multiply',before_rev+2,t)*tycoon.cultivation_factor((state_value->>'realm')::integer,(state_value->>'stage')::integer,attr) AND tycoon.attribute_at(attr,before_rev+1,t)=before_value AND tycoon.resonance_bonus(attr,before_rev+2,t)=10 AND rpg.commit(q)=receipt,'voluntary exact permanent attribute effect consumed; historical read unchanged');checks:=checks+1;
   seen:=array_append(seen,'resonance');
  ELSIF NOT(o.kind||':fallback'=ANY(seen)) THEN
   v:=jsonb_build_object('offer_id',o.id,'mode','fallback','actual_record','','consent',false,'compatible',true,'basis','synthetic genuine unavailability check');
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),sc,t));checks:=checks+1;
   v:=v||'{"compatible":false}';q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),sc,t);receipt:=pg_temp.checked(q);
   PERFORM rpg.require((SELECT count(*) FROM tycoon.entitlement WHERE source_kind='event_fallback' AND source_id=o.id)=CASE o.kind WHEN 'discovery' THEN 2 ELSE 1 END AND rpg.commit(q)=receipt,'actual fallback exact entitlement and retry');checks:=checks+1;
   seen:=array_append(seen,o.kind||':fallback');
  ELSIF NOT(o.kind||':delivered'=ANY(seen)) THEN
   record_ref:=gen_random_uuid();fact_ref:=gen_random_uuid();
   v:=jsonb_build_object('offer_id',o.id,'mode','delivered','actual_record',record_ref,'consent',false,'compatible',true,'basis','synthetic actual compatible independent offer');
   PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(fact_ref,'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),sc,t));checks:=checks+1;
   q:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',record_ref,'type','tycoon.event_delivery','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('offer_id',o.id,'kind',o.kind,'source_id',source_ref,'description','synthetic delivered benefit','access','synthetic actual usable route','basis','synthetic independent source')) ,t))||pg_temp.economic_fact(fact_ref,'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),ARRAY['record.create','event.emit','tycoon.resolve_event'],t);
   receipt:=pg_temp.checked(q);
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.event_resolution WHERE id=o.id AND actual_record=record_ref AND mode='delivered') AND NOT EXISTS(SELECT 1 FROM tycoon.entitlement WHERE source_kind='event_fallback' AND source_id=o.id) AND rpg.commit(q)=receipt,'actual event delivery and no substitute reward');checks:=checks+1;
   seen:=array_append(seen,o.kind||':delivered');
  ELSE CONTINUE;END IF;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.event_resolution_fact','tycoon.resolve_event',v,t),sc,t));checks:=checks+1;
  actual_cases:=actual_cases+1;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.event_resolution)=actual_cases AND NOT has_table_privilege('candidate_untrusted','tycoon.event_resolution','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.resolve_event(jsonb,jsonb)','EXECUTE'),'event receipt count and private authority');checks:=checks+1;
 RAISE NOTICE 'candidate event checks=% passed; actual event fulfillment cases=%/5; genuine additional days=%',checks,actual_cases,steps;
END $$;
