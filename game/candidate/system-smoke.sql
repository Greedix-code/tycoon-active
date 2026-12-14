-- Continues only within disposable synthetic testing installation.
CREATE FUNCTION pg_temp.at_effect(action text,args jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('action',action,'tick',t::text,'args',args)
$$;
CREATE FUNCTION pg_temp.time_req(effects jsonb,scopes text[],target bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('installation_id',id,'interface_version',1,'core_version',core_version,'request_id',gen_random_uuid(),'expected_revision',revision::text,'context_epoch',context_epoch::text,'config_digest',config_digest,'authorization',jsonb_build_object('reference','synthetic GM time authorization','max_tick',target::text,'scopes',to_jsonb(scopes),'mandates','[]'::jsonb),'target_tick',target::text,'effects',effects) FROM rpg.installation
$$;
DO $$
DECLARE i uuid:=(SELECT id FROM rpg.installation); p uuid:=(SELECT principal FROM tycoon.authority); anchor timestamp:='2000-01-10 20:00'; credit uuid; q jsonb; rec jsonb; out jsonb; effects jsonb; day_n integer; target bigint; draws bigint; checks integer:=0;
BEGIN
 PERFORM pg_temp.reject(pg_temp.time_req('[]',ARRAY['time.advance'],1));checks:=checks+1;
 q:=pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.system_start','{}')),ARRAY['tycoon.system_start']);
 PERFORM pg_temp.checked(q);
 PERFORM pg_temp.checked(pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.progress_start','{}')),ARRAY['tycoon.progress_start']));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.entitlement)=9 AND (SELECT count(*) FROM tycoon.day_receipt)=0,'initial entitlements and no partial day');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.system_start','{}')),ARRAY['tycoon.system_start']));checks:=checks+1;
 SELECT id INTO STRICT credit FROM tycoon.entitlement WHERE source_kind='awakening' AND ordinal=1;
 q:=pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.draw',jsonb_build_object('credit_id',credit))),ARRAY['tycoon.draw']);
 rec:=rpg.resolve(q);
 PERFORM rpg.require(rec->>'status'='preview_validated' AND NOT(rec?'effects') AND (SELECT count(*) FROM rpg.draws)=0,'preview leaks or consumes RNG');
 rec:=rpg.stage(q);
 PERFORM rpg.require(rec->>'status'='pending' AND (SELECT count(*) FROM tycoon.reward_grant)=0,'stage mutated grant');
 out:=rpg.apply_pending(i,(q->>'request_id')::uuid,rpg.digest(q));
 PERFORM rpg.require(out->>'status'='committed' AND rpg.verify(i,(q->>'request_id')::uuid,rpg.digest(q))->>'status'='verified' AND rpg.commit(q)=out AND (SELECT count(*) FROM rpg.draws)=3 AND (SELECT count(*) FROM tycoon.reward_grant)=1,'draw and replay');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.e('tycoon.draw',jsonb_build_object('credit_id',credit))),ARRAY['tycoon.draw']));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.req(jsonb_build_array(pg_temp.e('rng.draw',jsonb_build_object('id',gen_random_uuid(),'stream','tycoon.rarity','purpose','synthetic unauthorized draw','upper_bound','1000000000'))),ARRAY['rng.draw']));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req('[]',ARRAY['time.advance'],240));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',241)),ARRAY['time.advance','tycoon.daily'],241));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',1680)),ARRAY['time.advance','tycoon.daily'],1680));checks:=checks+1;
 -- Exact boundary resolution, separate operation from draw/activation.
 q:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',240)),ARRAY['time.advance','tycoon.daily'],240);
 out:=pg_temp.checked(q);
 PERFORM rpg.require((SELECT count(*) FROM tycoon.day_receipt)=1 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind='daily')=1 AND rpg.commit(q)=out,'daily replay');checks:=checks+1;
 effects:='[]';
 FOR day_n IN 2..7 LOOP effects:=effects||jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',tycoon.day_tick(anchor,day_n))); END LOOP;
 target:=tycoon.day_tick(anchor,7);
 PERFORM pg_temp.checked(pg_temp.time_req(effects,ARRAY['time.advance','tycoon.daily'],target));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.day_receipt)=7 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind='daily')=7 AND (SELECT count(*) FROM tycoon.offers WHERE kind='mission')>=1,'seven-day mission guarantee or credits');checks:=checks+1;
 -- Non-boundary passage is allowed, no artificial time charge.
 PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],target+10));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.day_receipt)=7,'ordinary time created day');checks:=checks+1;
 -- Month-end is deliberately fail-closed pending production period integration.
 effects:='[]';
 FOR day_n IN 8..22 LOOP effects:=effects||jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',tycoon.day_tick(anchor,day_n))); END LOOP;
 PERFORM pg_temp.reject(pg_temp.time_req(effects,ARRAY['time.advance','tycoon.daily'],tycoon.day_tick(anchor,22)));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.day_receipt)=7 AND (SELECT tick FROM rpg.installation)=target+10,'month close atomic rejection');checks:=checks+1;
 -- Exact pure odds boundaries; no production seed manipulation.
 PERFORM rpg.require(tycoon.fortune_variant(100,0)='permanent' AND tycoon.fortune_variant(100,1000000)='temporary' AND tycoon.fortune_variant(100,51000000)='ordinary' AND tycoon.binary(10,100,100)=100000000,'fortune mapping');
 checks:=checks+1;
 -- At least 17 draws (three initial + two per day); all accepted events preserved as entitlements/offers.
 PERFORM rpg.require((SELECT count(*) FROM rpg.draws)>=17 AND (SELECT count(*) FROM tycoon.reward_grant)=1 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind='awakening')=9,'draw and issuance cardinality');checks:=checks+1;
 -- Private read surface; role denial is tested on a synthetic non-owner.
 CREATE ROLE candidate_untrusted NOLOGIN;
 PERFORM rpg.require(NOT has_schema_privilege('candidate_untrusted','tycoon','USAGE') AND NOT has_table_privilege('candidate_untrusted','tycoon.reward_grant','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.draw(jsonb,jsonb)','EXECUTE'),'private System access');
 checks:=checks+1;
 RAISE NOTICE 'candidate System checks=% passed; no outcome details emitted',checks;
END $$;
