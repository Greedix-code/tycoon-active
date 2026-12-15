-- V2 isolated testing overlay. Install AFTER all unchanged candidate v1 SQL.
-- Never apply to an existing installation. Production configuration is a proposal, not deployment authorization.
DO $$ BEGIN
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.installation),'v2 overlay requires a fresh disposable database');
END $$;
CREATE TABLE tycoon.generator_config(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),doc jsonb NOT NULL);
INSERT INTO tycoon.generator_config(doc) VALUES(:'generator'::jsonb);
DO $$
DECLARE c jsonb; t jsonb;
BEGIN
 SELECT doc INTO STRICT c FROM tycoon.generator_config;
 PERFORM rpg.require(c->>'version'='2' AND c->>'theme_bound'='10000' AND jsonb_array_length(c->'themes')=3 AND c#>>'{themes,0,id}'='civilization' AND c#>>'{themes,0,weight}'='4500' AND c#>>'{themes,1,id}'='cultivation' AND c#>>'{themes,1,weight}'='4000' AND c#>>'{themes,2,id}'='personal_enhancement' AND c#>>'{themes,2,weight}'='1500' AND c->>'category_selection'='uniform_within_theme' AND c->'rarity_order'='["Common","Uncommon","Rare","Epic","Legendary","Mythic","Divine","Transcendent","Primordial"]'::jsonb AND c#>'{attributes,order}'='["STR","AGI","CON","INT","COM","PER","SPI","CHA","LUCK"]'::jsonb AND jsonb_array_length(c#>'{attributes,base_add_by_rarity}')=9 AND c#>>'{attributes,selection}'='uniform' AND c#>>'{generation,fixed_items}'='false' AND c#>>'{generation,reroll}'='false' AND c#>>'{generation,player_context_weighting}'='false','invalid v2 configuration');
 FOR t IN SELECT value FROM jsonb_array_elements(c->'themes') LOOP
  PERFORM rpg.require(jsonb_array_length(t->'categories')>0 AND (SELECT count(*)=count(DISTINCT v) FROM jsonb_array_elements_text(t->'categories') v),'invalid category set');
 END LOOP;
 PERFORM rpg.require((SELECT count(*)=1 FROM jsonb_array_elements(c->'themes') th(value) CROSS JOIN LATERAL jsonb_array_elements_text(th.value->'categories') x WHERE x='attribute') AND (c#>'{themes,2,categories}')?'attribute' AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(c#>'{attributes,base_add_by_rarity}') x WHERE x!~'^[1-9][0-9]*$'),'invalid attribute configuration');
END $$;
CREATE TABLE tycoon.generator_grant(
 credit_id uuid PRIMARY KEY REFERENCES tycoon.reward_grant(credit_id),
 revision bigint NOT NULL CHECK(revision>0),
 terms jsonb NOT NULL,
 attribute_draw_id uuid UNIQUE REFERENCES rpg.draws(id),
 attribute_name text CHECK(attribute_name IN ('STR','AGI','CON','INT','COM','PER','SPI','CHA','LUCK')),
 base_add numeric CHECK(base_add>0),
 CHECK((attribute_draw_id IS NULL)=(attribute_name IS NULL) AND (attribute_name IS NULL)=(base_add IS NULL))
);
CREATE FUNCTION tycoon.generator_theme(c jsonb,roll bigint) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT c->'themes'->tycoon.pick(ARRAY(SELECT (v->>'weight')::bigint FROM jsonb_array_elements(c->'themes') WITH ORDINALITY x(v,n) ORDER BY n),roll)
$$;
-- Pure mapping: no principal, state, inventory, mission or GM-selected outcome inputs.
CREATE FUNCTION tycoon.generator_terms(c jsonb,cls text,l numeric,theme_roll bigint,category_roll bigint,rarity_roll bigint,attribute_roll bigint DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE th jsonb; cat text; ri integer; attr text; gain text;
BEGIN
 th:=tycoon.generator_theme(c,theme_roll);
 PERFORM rpg.require(category_roll>=0 AND category_roll<jsonb_array_length(th->'categories'),'invalid category roll');
 cat:=th->'categories'->>category_roll::integer;
 ri:=tycoon.pick(tycoon.rarity(cls,l),rarity_roll);
 IF cat='attribute' THEN
  PERFORM rpg.require(attribute_roll IS NOT NULL AND attribute_roll>=0 AND attribute_roll<9,'attribute roll required');
  attr:=c#>'{attributes,order}'->>attribute_roll::integer;
  gain:=c#>'{attributes,base_add_by_rarity}'->>ri;
 ELSE
  PERFORM rpg.require(attribute_roll IS NULL,'unexpected attribute roll');
 END IF;
 RETURN jsonb_build_object('theme',th->>'id','category',cat,'rarity_index',ri,'rarity',c->'rarity_order'->>ri,'attribute',attr,'base_add',gain);
END $$;
CREATE FUNCTION tycoon.generator_base_add(attr text,rev bigint,t bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(sum(x.base_add),0) FROM tycoon.generator_grant x JOIN tycoon.reward_grant g USING(credit_id)
 WHERE x.attribute_name=attr AND x.revision<rev AND g.tick<=t
$$;
-- Historical Luck: exclude later same-tick operations, and freeze every draw in a batch.
CREATE FUNCTION tycoon.generator_luck(t bigint,rev bigint,include_day_op uuid DEFAULT NULL,exclude_day uuid DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT 100+tycoon.generator_base_add('LUCK',rev,t)
 +25*(SELECT count(*) FROM tycoon.day_receipt d JOIN rpg.operations o ON o.id=d.operation_id WHERE d.tick<=t AND d.fortune='permanent' AND d.id IS DISTINCT FROM exclude_day AND (o.committed_revision<rev OR d.operation_id=include_day_op))
 +50*(SELECT count(*) FROM tycoon.fortune_activation a JOIN rpg.operations o ON o.id=a.operation_id WHERE a.tick<=t AND t<a.expires_tick AND o.committed_revision<rev)
$$;
CREATE OR REPLACE FUNCTION tycoon.luck(at_tick bigint,exclude_day uuid DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT 100+tycoon.generator_base_add('LUCK',9223372036854775807,at_tick)
 +25*(SELECT count(*) FROM tycoon.day_receipt d WHERE d.tick<=at_tick AND d.fortune='permanent' AND d.id IS DISTINCT FROM exclude_day)
 +50*(SELECT count(*) FROM tycoon.fortune_activation a WHERE a.tick<=at_tick AND at_tick<a.expires_tick)
$$;
CREATE OR REPLACE FUNCTION tycoon.draw(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c tycoon.entitlement%ROWTYPE; conf jsonb; th jsonb; cat text; a jsonb; b jsonb; rr jsonb; ar jsonb; terms jsonb; idx bigint; l numeric; g tycoon.reward_grant%ROWTYPE; t bigint:=rpg.uint(ctx->'tick'); rev bigint:=(ctx->>'revision')::bigint; op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.draw'); PERFORM rpg.keys(d,ARRAY['credit_id'],ARRAY['credit_id']);
 SELECT * INTO STRICT c FROM tycoon.entitlement WHERE id=(d->>'credit_id')::uuid;
 PERFORM rpg.require(c.tick<=t AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE credit_id=c.id),'credit consumed or not yet issued');
 SELECT doc INTO STRICT conf FROM tycoon.generator_config;
 PERFORM rpg.require(ctx#>>'{module_config,generator_digest}'=rpg.digest(conf),'generator digest mismatch');
 SELECT next_index INTO STRICT idx FROM rpg.streams WHERE name='tycoon.rarity' FOR UPDATE;
 l:=tycoon.generator_luck(t,rev);
 a:=tycoon.day_draw(ctx,c.id,'tycoon.theme',10000);
 th:=tycoon.generator_theme(conf,(a->>'result')::bigint);
 b:=tycoon.day_draw(ctx,c.id,'tycoon.category',jsonb_array_length(th->'categories'));
 cat:=th->'categories'->>(b->>'result')::integer;
 rr:=tycoon.day_draw(ctx,c.id,'tycoon.rarity',1000000000);
 IF cat='attribute' THEN ar:=tycoon.day_draw(ctx,c.id,'tycoon.reward_attribute',9); END IF;
 terms:=tycoon.generator_terms(conf,c.class,l,(a->>'result')::bigint,(b->>'result')::bigint,(rr->>'result')::bigint,(ar->>'result')::bigint);
 -- Compatibility bridge: a durable grant identity, never an old predefined catalog entry.
 INSERT INTO tycoon.reward_grant VALUES(c.id,c.principal,op,t,c.class,l,rpg.digest(conf),ctx->>'config_digest','{}'::jsonb,(rr->>'id')::uuid,(a->>'id')::uuid,(b->>'id')::uuid,idx,'G-'||((terms->>'rarity_index')::integer+1)||'-'||c.id||'-B',1) RETURNING * INTO g;
 INSERT INTO tycoon.generator_grant VALUES(c.id,rev,terms,(ar->>'id')::uuid,terms->>'attribute',(terms->>'base_add')::numeric);
 RETURN jsonb_build_object('credit_id',c.id,'grant_digest',rpg.digest(to_jsonb(g)),'generator_version',2,'terms',terms,'delivery',CASE WHEN cat='attribute' THEN 'automatic_settled' ELSE 'pending_generation' END);
END $$;
CREATE FUNCTION tycoon.generator_verify_grant(g tycoon.reward_grant,rev bigint) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE x tycoon.generator_grant%ROWTYPE; c tycoon.entitlement%ROWTYPE; conf jsonb; th jsonb; a rpg.draws%ROWTYPE; b rpg.draws%ROWTYPE; rr rpg.draws%ROWTYPE; ar rpg.draws%ROWTYPE; expected jsonb; req jsonb; cat text;
BEGIN
 SELECT * INTO STRICT x FROM tycoon.generator_grant WHERE credit_id=g.credit_id;
 SELECT * INTO STRICT c FROM tycoon.entitlement WHERE id=g.credit_id;
 SELECT doc INTO STRICT conf FROM tycoon.generator_config;
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=g.operation_id;
 PERFORM rpg.require(g.principal=c.principal AND g.class=c.class AND g.tick>=c.tick AND x.revision=rev AND g.luck=tycoon.generator_luck(g.tick,rev) AND g.pool_digest=rpg.digest(conf) AND g.owned='{}'::jsonb AND g.quantity=1 AND g.config_digest=(SELECT config_digest FROM rpg.installation) AND (SELECT count(*) FROM jsonb_array_elements(req->'effects') z WHERE z->>'action'='tycoon.draw' AND z#>>'{args,credit_id}'=g.credit_id::text AND (z->>'tick')::bigint=g.tick)=1,'v2 frozen grant authority mismatch');
 a:=tycoon.read_draw(g.operation_id,g.credit_id,'tycoon.theme',10000,g.family_id);
 th:=tycoon.generator_theme(conf,a.result);
 b:=tycoon.read_draw(g.operation_id,g.credit_id,'tycoon.category',jsonb_array_length(th->'categories'),g.entry_draw_id);
 rr:=tycoon.read_draw(g.operation_id,g.credit_id,'tycoon.rarity',1000000000,g.rarity_id);
 cat:=th->'categories'->>b.result::integer;
 IF cat='attribute' THEN ar:=tycoon.read_draw(g.operation_id,g.credit_id,'tycoon.reward_attribute',9,x.attribute_draw_id); END IF;
 expected:=tycoon.generator_terms(conf,c.class,g.luck,a.result,b.result,rr.result,ar.result);
 PERFORM rpg.require(rr.draw_index=g.rarity_index AND x.terms=expected AND g.entry_id='G-'||((expected->>'rarity_index')::integer+1)||'-'||g.credit_id||'-B' AND x.attribute_name IS NOT DISTINCT FROM expected->>'attribute' AND x.base_add IS NOT DISTINCT FROM (expected->>'base_add')::numeric AND (x.attribute_draw_id IS NOT NULL)=(cat='attribute'),'v2 exact grant or attribute mismatch');
END $$;
ALTER TABLE tycoon.generator_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE tycoon.generator_grant ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.generator_config FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.generator_grant FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();


CREATE OR REPLACE FUNCTION tycoon.system_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; orig tycoon.origin%ROWTYPE; req jsonb; prior bigint; target bigint; current_revision bigint; n bigint; delta bigint; g tycoon.reward_grant%ROWTYPE; credit tycoon.entitlement%ROWTYPE; d tycoon.day_receipt%ROWTYPE; p jsonb; a rpg.draws%ROWTYPE; b rpg.draws%ROWTYPE; c rpg.draws%ROWTYPE; w bigint[]; elig jsonb; chosen jsonb; bound bigint; l numeric; gap integer; m boolean; expected_kind integer; quality boolean; f text; ai integer; expected_credits integer:=0; expected_offers integer:=0; found_origin boolean; count_days bigint; count_activations bigint; count_grants bigint; old_day bigint; new_day bigint; old_date date; new_date date; pending_before boolean; pending_after boolean; month_before boolean; closing_date date;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 SELECT tick,revision INTO STRICT prior,current_revision FROM rpg.installation;
 IF current_revision=(ctx->>'revision')::bigint THEN SELECT (data->>'prior_tick')::bigint INTO STRICT prior FROM rpg.events WHERE id=op AND type='core.turn'; END IF;
 target:=rpg.uint(req->'target_tick');
 SELECT * INTO orig FROM tycoon.origin; found_origin:=FOUND;
 SELECT count(*) INTO count_days FROM tycoon.day_receipt WHERE operation_id=op;
 SELECT count(*) INTO count_activations FROM tycoon.fortune_activation WHERE operation_id=op;
 SELECT count(*) INTO count_grants FROM tycoon.reward_grant WHERE operation_id=op;
 PERFORM rpg.require((count_days=0 OR (count_activations=0 AND count_grants=0)) AND (count_activations=0 OR count_grants=0),'separate daily, activation and draw operations to freeze inputs');
 IF NOT found_origin THEN PERFORM rpg.require(target=prior,'no fictional advancement before System origin');
 ELSE
  old_day:=tycoon.day_index(orig.anchor,prior); new_day:=tycoon.day_index(orig.anchor,target);
  old_date:=tycoon.date_at(orig.anchor,old_day); new_date:=tycoon.date_at(orig.anchor,new_day);
  pending_before:=old_day>0 AND extract(day FROM old_date)=1 AND prior=tycoon.day_tick(orig.anchor,old_day) AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt x WHERE x.day_index=old_day AND x.operation_id<>op);
  pending_after:=new_day>old_day AND extract(day FROM new_date)=1 AND target=tycoon.day_tick(orig.anchor,new_day) AND req->'stop_at_due'='true'::jsonb AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt x WHERE x.day_index=new_day);
  IF pending_before THEN
   month_before:=EXISTS(SELECT 1 FROM tycoon.month_close x WHERE x.month_start=(old_date-interval '1 month')::date AND x.operation_id<>op);
   PERFORM rpg.require(target=prior AND jsonb_array_length(req->'effects')=1 AND req#>>'{effects,0,action}'=CASE WHEN month_before THEN 'tycoon.daily' ELSE 'tycoon.period' END,'resolve month and daily boundary first');
   PERFORM rpg.require(CASE WHEN month_before THEN count_days=1 ELSE count_days=0 AND EXISTS(SELECT 1 FROM tycoon.month_close x WHERE x.operation_id=op) END,'incomplete month boundary action');
  ELSE
   PERFORM rpg.require(date_trunc('month',old_date)=date_trunc('month',new_date) OR (pending_after IS TRUE AND date_trunc('month',old_date)+interval '1 month'=new_date::timestamp),'stop at next month boundary');
   delta:=new_day-old_day-CASE WHEN pending_after IS TRUE THEN 1 ELSE 0 END;
   PERFORM rpg.require(delta=count_days AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt x WHERE x.operation_id=op AND (x.tick<=prior OR x.tick>target)),'mandatory daily accounting missing or out of span');
   IF pending_after IS TRUE THEN
    PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(req->'effects') x WHERE rpg.uint(x->'tick')=target),'no discretionary effect at unresolved month boundary');
   END IF;
  END IF;
  IF orig.operation_id=op THEN
   FOR n IN 1..9 LOOP PERFORM tycoon.check_credit(op,orig.principal,'awakening',orig.principal,n::integer,'standard',0); END LOOP;
   expected_credits:=expected_credits+9;
  END IF;
 END IF;
 SELECT doc INTO STRICT p FROM tycoon.catalog;
 FOR d IN SELECT * FROM tycoon.day_receipt WHERE operation_id=op ORDER BY day_index LOOP
  PERFORM rpg.require(d.id=tycoon.id_for(orig.principal,'day:'||d.day_index) AND d.tick=tycoon.day_tick(orig.anchor,d.day_index) AND d.local_date=tycoon.date_at(orig.anchor,d.day_index) AND (extract(day FROM d.local_date)<>1 OR EXISTS(SELECT 1 FROM tycoon.month_close WHERE month_start=(d.local_date-interval '1 month')::date)),'calendar receipt mismatch');
  l:=tycoon.generator_luck(d.tick,(ctx->>'revision')::bigint,op,d.id); PERFORM rpg.require(l=d.luck,'daily frozen Luck mismatch');
  gap:=tycoon.mission_gap(d.day_index-1,d.tick,(ctx->>'revision')::bigint);
  a:=tycoon.read_draw(op,d.id,'tycoon.mission',1000000000,d.mission_draw); m:=gap>=7 OR a.result<300000000;
  PERFORM rpg.require(m=d.mission_issued AND d.days_since_issue=CASE WHEN m THEN 0 ELSE gap END,'mission cadence mismatch');
  PERFORM tycoon.check_credit(op,orig.principal,'daily',d.id,1,'standard',d.tick); expected_credits:=expected_credits+1;
  IF m THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.offers z WHERE z.day_id=d.id AND z.kind='mission' AND z.operation_id=op),'missing mission offer'); expected_offers:=expected_offers+1; END IF;
  a:=tycoon.read_draw(op,d.id,'tycoon.system_event',1000000000,d.event_draw); expected_kind:=NULL; quality:=false; f:=NULL; ai:=NULL;
  IF a.result<tycoon.binary(10,100,l) THEN
   b:=tycoon.read_draw(op,d.id,'tycoon.event_kind',100,d.kind_draw); expected_kind:=tycoon.pick(ARRAY[30,25,20,15,10]::bigint[],b.result)+1;
   c:=tycoon.read_draw(op,d.id,'tycoon.event_quality',1000000000,d.quality_draw); quality:=c.result<tycoon.binary(10,100,l);
   IF expected_kind=1 OR expected_kind=2 THEN PERFORM tycoon.check_credit(op,orig.principal,'event',d.id,1,CASE WHEN expected_kind=1 THEN 'standard' ELSE 'premium' END,d.tick); expected_credits:=expected_credits+1; END IF;
   IF expected_kind=2 THEN
    a:=tycoon.read_draw(op,d.id,'tycoon.fortune_variant',1000000000,d.fortune_draw); f:=tycoon.fortune_variant(l,a.result);
    IF f='temporary' THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.offers z WHERE z.day_id=d.id AND z.kind='temporary_fortune' AND z.operation_id=op),'missing temporary fortune'); expected_offers:=expected_offers+1; END IF;
   END IF;
   IF expected_kind=4 THEN a:=tycoon.read_draw(op,d.id,'tycoon.event_attribute',8,d.attribute_draw); ai:=a.result::integer; END IF;
   IF expected_kind IN (3,4,5) THEN PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.offers z WHERE z.day_id=d.id AND z.kind=CASE expected_kind WHEN 3 THEN 'discovery' WHEN 4 THEN 'resonance' ELSE 'service' END AND z.operation_id=op),'missing event entitlement'); expected_offers:=expected_offers+1; END IF;
   IF quality THEN PERFORM tycoon.check_credit(op,orig.principal,'event_quality',d.id,1,'premium',d.tick); expected_credits:=expected_credits+1; END IF;
  END IF;
  PERFORM rpg.require(d.event_kind IS NOT DISTINCT FROM expected_kind AND d.enhanced=quality AND d.fortune IS NOT DISTINCT FROM f AND d.attribute_index IS NOT DISTINCT FROM ai AND (d.fortune_draw IS NOT NULL)=(expected_kind IS NOT DISTINCT FROM 2) AND (d.attribute_draw IS NOT NULL)=(expected_kind IS NOT DISTINCT FROM 4),'System event mapping mismatch');
 END LOOP;
 FOR g IN SELECT * FROM tycoon.reward_grant WHERE operation_id=op LOOP
  PERFORM tycoon.generator_verify_grant(g,(ctx->>'revision')::bigint);
 END LOOP;
 PERFORM rpg.require(expected_credits+tycoon.progress_credit_count(op)+tycoon.mission_credit_count(op)+tycoon.milestone_credit_count(op)+tycoon.financial_credit_count(op)+tycoon.event_credit_count(op)=(SELECT count(*) FROM tycoon.entitlement WHERE operation_id=op) AND expected_offers=(SELECT count(*) FROM tycoon.offers WHERE operation_id=op),'unaccounted System issuance');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.fortune_activation x JOIN tycoon.day_receipt y ON y.id=x.day_id WHERE x.operation_id=op AND (y.fortune<>'temporary' OR x.tick<y.tick OR x.expires_tick<>x.tick+10080)),'fortune activation mismatch');
 -- Prohibit raw draws on private System streams: only receipt-linked draws are lawful.
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.draws x WHERE x.operation_id=op AND x.stream LIKE 'tycoon.%' AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt y WHERE y.operation_id=op AND x.id IN (y.mission_draw,y.event_draw,y.kind_draw,y.quality_draw,y.attribute_draw,y.fortune_draw)) AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant y WHERE y.operation_id=op AND x.id IN (y.rarity_id,y.family_id,y.entry_draw_id)) AND NOT EXISTS(SELECT 1 FROM tycoon.generator_grant gg JOIN tycoon.reward_grant rg USING(credit_id) WHERE rg.operation_id=op AND gg.attribute_draw_id=x.id) AND NOT tycoon.mission_draw_link(op,x.id) AND NOT tycoon.world_draw_link(op,x.id) AND NOT tycoon.conflict_draw_link(op,x.id) AND NOT tycoon.risk_draw_link(op,x.id)),'unlinked System draw');
 RETURN jsonb_build_object('status','ok','origin',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.origin x WHERE operation_id=op)),'days',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day_index),'[]') FROM tycoon.day_receipt x WHERE operation_id=op)),'credits',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.entitlement x WHERE operation_id=op)),'offers',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.offers x WHERE operation_id=op)),'grants',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.credit_id),'[]') FROM tycoon.reward_grant x WHERE operation_id=op)),'generator_grants',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(gg) ORDER BY gg.credit_id),'[]') FROM tycoon.generator_grant gg JOIN tycoon.reward_grant rg USING(credit_id) WHERE rg.operation_id=op)),'fortune',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day_id),'[]') FROM tycoon.fortune_activation x WHERE operation_id=op)));
END $$;

CREATE OR REPLACE FUNCTION tycoon.validate(ctx jsonb,cfg jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p jsonb; a timestamp without time zone;
BEGIN
 PERFORM rpg.keys(cfg,ARRAY['mode','anchor','pool_digest','base_attributes','adapter_digest','genesis_required','generator_digest'],ARRAY['mode','anchor','pool_digest','base_attributes','adapter_digest','generator_digest']);
 PERFORM rpg.require(NOT(cfg?'genesis_required') OR jsonb_typeof(cfg->'genesis_required')='boolean','strict genesis profile flag must be boolean');
 PERFORM rpg.require((cfg->>'mode'='candidate-testing-only' OR (cfg->>'mode'='production' AND cfg->'genesis_required'='true'::jsonb)) AND cfg->>'generator_digest'=(SELECT rpg.digest(doc) FROM tycoon.generator_config),'exact v2 configuration required');
 SELECT doc INTO STRICT p FROM tycoon.catalog;
 a:=(cfg->>'anchor')::timestamp;
 PERFORM tycoon.validate_attributes(cfg->'base_attributes');
 PERFORM tycoon.validate_adapters(cfg->>'adapter_digest');
 PERFORM rpg.require((cfg->>'mode'='candidate-testing-only' OR (cfg->>'mode'='production' AND cfg->'genesis_required'='true'::jsonb)) AND cfg->>'pool_digest'=rpg.digest(p) AND date_trunc('minute',a)=a AND p->>'version'='1' AND jsonb_array_length(p->'tiers')=9 AND jsonb_array_length(p->'families')=9,'candidate configuration mismatch');
 PERFORM rpg.require((SELECT count(*)=162 AND count(DISTINCT e->>'id')=162 FROM jsonb_array_elements(p->'entries') e),'catalog entry count or identity');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'tiers') t CROSS JOIN jsonb_array_elements_text(p->'families') f WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p->'entries') e WHERE e->>'tier'=t AND e->>'family'=f AND e->>'repeat'='stackable independent instance')),'catalog exhaustion');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p->'entries') e WHERE NOT(e ?& ARRAY['id','tier','family','name','effect','weight','quantity','repeat','activation','limits','duration','scope']) OR NOT(p->'tiers'?(e->>'tier')) OR NOT(p->'families'?(e->>'family')) OR e->>'repeat' NOT IN ('unique','stackable independent instance') OR jsonb_typeof(e->'weight')<>'number' OR (e->>'weight')!~'^[1-9][0-9]*$' OR jsonb_typeof(e->'quantity')<>'number' OR (e->>'quantity')!~'^[1-9][0-9]*$'),'catalog nested validation');
 RETURN '{"status":"ok"}';
END $$;

CREATE OR REPLACE FUNCTION tycoon.attribute_at(attr text,rev bigint,through_tick bigint) RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE b numeric; w numeric; c jsonb;
BEGIN
 IF attr='LUCK' THEN RETURN tycoon.generator_luck(through_tick,rev); END IF;
 PERFORM rpg.require(attr=ANY(ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA']),'unknown attribute');
 SELECT tycoon.decimal(attributes->attr) INTO STRICT b FROM tycoon.progress_origin;
 w:=tycoon.work_fixed('training',tycoon.prior_numerator('training',attr,rev,through_tick));
 c:=tycoon.cultivation_at(rev,through_tick);
 RETURN (b+tycoon.generator_base_add(attr,rev,through_tick)+tycoon.isqrt(div(w*1000000000000::numeric,10))/1000000000000::numeric+tycoon.effect_total('base',attr,'add',rev,through_tick)+tycoon.resonance_bonus(attr,rev,through_tick))*tycoon.effect_total('modifier',attr,'multiply',rev,through_tick)*tycoon.cultivation_factor((c->>'realm')::integer,(c->>'stage')::integer,attr);
END $$;

CREATE OR REPLACE FUNCTION tycoon.finish_genesis(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;v jsonb;p uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;tr tycoon.treasury%ROWTYPE;tid uuid;snap jsonb;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.finish_genesis');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 PERFORM rpg.require(rpg.uint(ctx->'tick')=0 AND (ctx#>'{authorization,scopes}')?'tycoon.genesis' AND (SELECT tick FROM rpg.installation)=0 AND NOT EXISTS(SELECT 1 FROM tycoon.genesis_receipt),'explicit one-time zero-time genesis required');
 SELECT principal INTO STRICT p FROM tycoon.authority WHERE operation_id=op;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.genesis_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=0;
 v:=f.data;snap:=tycoon.genesis_terms(v,p,op,rev);
 SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency='CR' AND operation_id=op;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.origin WHERE principal=p AND operation_id=op AND anchor='2146-05-09 16:40:00'::timestamp) AND EXISTS(SELECT 1 FROM tycoon.progress_origin WHERE principal=p AND operation_id=op AND attributes='{"STR":"91","AGI":"96","CON":"89","INT":"111","COM":"105","PER":"101","SPI":"108","CHA":"92","LUCK":"100"}'::jsonb) AND EXISTS(SELECT 1 FROM tycoon.opening_grant WHERE principal=p AND operation_id=op) AND (SELECT count(*) FROM tycoon.reward_grant g JOIN tycoon.entitlement e ON e.id=g.credit_id WHERE g.operation_id=op AND e.operation_id=op AND e.source_kind='awakening' AND e.class='standard' AND e.principal=p)=9 AND (SELECT count(*) FROM rpg.draws WHERE operation_id=op)=27+(SELECT count(*) FROM tycoon.generator_grant gg JOIN tycoon.reward_grant rg USING(credit_id) WHERE rg.operation_id=op AND gg.attribute_draw_id IS NOT NULL),'atomic canonical origins, cash and nine genuine awakening draws required');
 PERFORM rpg.require(tycoon.balance(tr.beneficiary)=100000 AND NOT EXISTS(SELECT 1 FROM tycoon.control) AND NOT EXISTS(SELECT 1 FROM tycoon.equity_step) AND NOT EXISTS(SELECT 1 FROM tycoon.control_change) AND NOT EXISTS(SELECT 1 FROM tycoon.progress_entry) AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step) AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_method) AND NOT EXISTS(SELECT 1 FROM rpg.records WHERE type='tycoon.mandate') AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt),'no inferred wealth, power, mandate or elapsed day at opening');
 tid:=tycoon.transfer(ctx,f.id,'ordinary-opening-balance',tr.issuer,tr.beneficiary,12600);
 INSERT INTO tycoon.genesis_receipt VALUES(true,f.id,p,(v->>'assistant')::uuid,op,rev,(v->>'profile_id')::uuid,(v->>'assistant_profile_id')::uuid,(v->>'introduction_id')::uuid,(v->>'recall_id')::uuid,(v->>'skill_id')::uuid,(v->>'context_id')::uuid,tid,v,snap);
 RETURN jsonb_build_object('status','awakening_initialized','reward_deliveries','pending','assistant_introduction','available');
END $$;

CREATE OR REPLACE FUNCTION tycoon.genesis_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;g tycoon.genesis_receipt%ROWTYPE;f rpg.events%ROWTYPE;tr tycoon.treasury%ROWTYPE;a rpg_ledger.transfers%ROWTYPE;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR g IN SELECT * FROM tycoon.genesis_receipt WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=g.id AND type='tycoon.genesis_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=0;
  SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency='CR' AND operation_id=op;
  SELECT * INTO STRICT a FROM rpg_ledger.transfers WHERE id=g.ordinary_transfer;
  PERFORM rpg.require(g.revision=rev AND g.evidence=f.data AND g.snapshots=tycoon.genesis_terms(f.data,g.principal,op,rev) AND g.assistant::text=f.data->>'assistant' AND g.profile_id::text=f.data->>'profile_id' AND g.assistant_profile_id::text=f.data->>'assistant_profile_id' AND g.introduction_id::text=f.data->>'introduction_id' AND g.recall_id::text=f.data->>'recall_id' AND g.skill_id::text=f.data->>'skill_id' AND g.context_id::text=f.data->>'context_id' AND req#>'{authorization,scopes}'?'tycoon.genesis' AND req->>'target_tick'='0' AND req#>>'{effects,0,tick}'='0' AND req->'effects'->(jsonb_array_length(req->'effects')-1)->>'action'='tycoon.finish_genesis','genesis identity, evidence and final action mismatch');
  PERFORM rpg.require(a.id=tycoon.id_for(g.id,'ordinary-opening-balance') AND a.operation_id=op AND a.revision=rev AND a.tick=0 AND a.debit=tr.issuer AND a.credit=tr.beneficiary AND a.denomination='CR' AND a.amount=12600 AND EXISTS(SELECT 1 FROM tycoon.authority WHERE principal=g.principal AND operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.origin WHERE principal=g.principal AND operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.progress_origin WHERE principal=g.principal AND operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.opening_grant WHERE principal=g.principal AND operation_id=op) AND (SELECT count(*) FROM tycoon.reward_grant WHERE operation_id=op)=9 AND (SELECT count(*) FROM rpg.draws WHERE operation_id=op)=27+(SELECT count(*) FROM tycoon.generator_grant gg JOIN tycoon.reward_grant rg USING(credit_id) WHERE rg.operation_id=op AND gg.attribute_draw_id IS NOT NULL) AND (SELECT count(*) FROM rpg_ledger.transfers WHERE operation_id=op)=2,'genesis actual funding and complete atomic draw receipt mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.genesis_receipt WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.finish_genesis'),'genesis action coverage mismatch');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.type IN('tycoon.assistant_introduction','tycoon.opening_context') AND r.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.genesis_receipt g2 WHERE r.id IN(g2.introduction_id,g2.context_id) AND g2.operation_id=op)),'unlinked guaranteed assistant introduction');
 -- Strict genesis profile is opt-in for synthetic opening; ordinary legacy module fixtures remain isolated.
 IF (SELECT config#>>'{modules,tycoon,config,genesis_required}' FROM rpg.installation)='true' THEN
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.genesis_receipt) OR (NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM tycoon.authority)),'strict candidate opening must be complete in first state operation');
 END IF;
 RETURN jsonb_build_object('status','ok','genesis',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.genesis_receipt x WHERE operation_id=op)));
END $$;

CREATE OR REPLACE FUNCTION tycoon.read_opening(i uuid,rev bigint,epoch bigint,cfg text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;g tycoon.genesis_receipt%ROWTYPE;pending bigint;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT * INTO g FROM tycoon.genesis_receipt;
 IF NOT FOUND THEN RETURN jsonb_build_object('revision',f.revision::text,'status','not_initialized');END IF;
 SELECT count(*) INTO pending FROM tycoon.reward_grant rg JOIN tycoon.entitlement e ON e.id=rg.credit_id WHERE e.source_kind='awakening' AND NOT EXISTS(SELECT 1 FROM tycoon.generator_grant gg WHERE gg.credit_id=rg.credit_id AND gg.attribute_name IS NOT NULL) AND (SELECT count(*) FROM tycoon.reward_delivery rd WHERE rd.credit_id=rg.credit_id)<rg.quantity;
 RETURN jsonb_build_object('revision',f.revision::text,'status','initialized','opening_tick','0','awakening_draws',9,'undelivered_awakening_draws',pending,'ordinary_context',jsonb_build_object('employment',g.snapshots#>>'{context,data,employment}','occupation',g.snapshots#>>'{context,data,occupation}','residence_type',g.snapshots#>>'{context,data,residence_type}','rent_status',g.snapshots#>>'{context,data,rent_status}'),'assistant',jsonb_build_object('display_name',g.snapshots#>>'{assistant_profile,data,display_name}','professional_scope',g.snapshots#>>'{introduction,data,professional_scope}','contact_route',g.snapshots#>>'{introduction,data,contact_route}'));
END $$;

CREATE OR REPLACE FUNCTION tycoon.deliver(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; g tycoon.reward_grant%ROWTYPE; r rpg.records%ROWTYPE; v jsonb; a jsonb; ordinal_value integer; delivery_ref uuid; skill_ref uuid; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; tick_value bigint:=rpg.uint(ctx->'tick'); ad text;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.deliver'); PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.delivery_fact' AND visibility='private'; v:=f.data;
 PERFORM rpg.keys(v,ARRAY['credit_id','ordinal','entry_id','actual_record','skill_id','basis'],ARRAY['credit_id','ordinal','entry_id','actual_record','skill_id','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=(v->>'credit_id')::uuid;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.generator_grant gg WHERE gg.credit_id=g.credit_id),'v2 generated reward delivery integration not installed; preserve grant');
 SELECT * INTO STRICT r FROM rpg.records WHERE rpg.records.id=(v->>'actual_record')::uuid AND NOT archived;
 ordinal_value:=rpg.uint(v->'ordinal')::integer; skill_ref:=nullif(v->>'skill_id','')::uuid;
 a:=tycoon.adapter_for(g.entry_id); SELECT rpg.digest(doc) INTO STRICT ad FROM tycoon.adapter_catalog;
 PERFORM rpg.require(f.tick=tick_value AND f.revision<=rev AND g.tick<=tick_value AND ordinal_value BETWEEN 1 AND g.quantity AND g.entry_id=v->>'entry_id' AND r.entity_id=g.principal AND ad=ctx#>>'{module_config,adapter_digest}','invalid actual delivery evidence');
 IF a->>'adapter'='title_delivery' THEN
  PERFORM rpg.require(r.type='tycoon.asset_title' AND tycoon.decimal(r.data->'ownership_fraction')=1 AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=(r.data->>'asset_id')::uuid AND e.type IN ('tycoon.asset','tycoon.organization') AND NOT archived),'actual full ownership title required');
 ELSE
  PERFORM rpg.require(r.type='tycoon.reward_instance' AND r.visibility='private' AND r.data->>'credit_id'=g.credit_id::text AND rpg.uint(r.data->'ordinal')=ordinal_value AND r.data->>'entry_id'=g.entry_id AND r.data->>'adapter'=a->>'adapter','actual reward instance identity mismatch');
  PERFORM rpg.nonempty(r.data->>'basis'); PERFORM rpg.nonempty(r.data->>'description');
 END IF;
 IF a->>'adapter'='mastery_entitlement' AND right(g.entry_id,2)='-A' THEN
  PERFORM rpg.require(skill_ref IS NOT NULL,'direct mastery requires actual skill scope');
 ELSE PERFORM rpg.require(skill_ref IS NULL,'unexpected delivery mastery scope'); END IF;
 delivery_ref:=tycoon.id_for(g.credit_id,'delivery:'||ordinal_value);
 INSERT INTO tycoon.reward_delivery VALUES(delivery_ref,g.credit_id,ordinal_value,g.principal,g.entry_id,ad,f.id,r.id,to_jsonb(r),op,rev,tick_value);
 PERFORM tycoon.title_reward(ctx,delivery_ref);
 PERFORM tycoon.equity_reward(ctx,delivery_ref);
 PERFORM tycoon.comprehend_reward(ctx,delivery_ref);
 PERFORM tycoon.material_receive(ctx,delivery_ref);
 IF skill_ref IS NOT NULL THEN PERFORM tycoon.apply_adapter(ctx,delivery_ref,f.id,'direct_mastery',skill_ref); END IF;
 RETURN jsonb_build_object('delivery_id',delivery_ref,'credit_id',g.credit_id,'ordinal',ordinal_value,'status','delivered');
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;

UPDATE rpg.modules SET version='0.3.0-candidate' WHERE name='tycoon' AND version='0.2.0-candidate';
