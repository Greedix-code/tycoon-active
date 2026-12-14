DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;old tycoon.frontier_use%ROWTYPE;fid uuid:=gen_random_uuid();outid uuid:=gen_random_uuid();q jsonb;r jsonb;v jsonb;stage_value integer;ap numeric;ids uuid[];
BEGIN
 SELECT * INTO STRICT old FROM tycoon.frontier_use WHERE kind='inspect' ORDER BY revision DESC LIMIT 1;
 SELECT * INTO STRICT f FROM rpg.installation;stage_value:=tycoon.capability_stage(f.revision+1);ap:=tycoon.ap_total(f.revision);
 PERFORM rpg.require(stage_value>=12,'actual advanced fixture stage');
 SELECT array_agg(x::uuid) INTO ids FROM jsonb_array_elements_text(old.evidence->'inputs') x;
 q:=pg_temp.time_req(pg_temp.frontier_effects(fid,outid,p,'inspect',old.evidence->'anchors',old.evidence->'laws',old.evidence->'inputs',(old.evidence->>'map_id')::uuid,'','',t),ARRAY['record.create','event.emit','tycoon.use_frontier'],t);
 r:=pg_temp.measured('advanced earned capability',q,ids||ARRAY[(old.evidence->>'map_id')::uuid]);
 SELECT * INTO STRICT f FROM rpg.installation;
 v:=tycoon.read_frontier(f.id,f.revision,f.context_epoch,f.config_digest,ARRAY[outid]);
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.frontier_use WHERE output_id=outid AND stage>=12) AND jsonb_array_length(v->'results')=1 AND tycoon.ap_total(f.revision)=ap AND f.tick=t AND NOT(v?'config_digest'),'actual advanced outcome and no unauthorized time or AP');
 RAISE NOTICE 'T23 advanced integrated assertions passed; safe result bytes=%; persisted for fresh connection verification',octet_length(v::text);
END $$;
