CREATE FUNCTION tycoon.rarity(cls text,luck numeric) RETURNS bigint[] LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE base bigint[]; outw bigint[]:='{}'; prev bigint:=1000000000; q bigint; p bigint; k integer;
BEGIN
 base:=CASE cls WHEN 'standard' THEN ARRAY[3000,2700,2300,1300,500,140,45,12,3] WHEN 'premium' THEN ARRAY[1000,2000,3000,2500,1000,350,110,32,8] WHEN 'supreme' THEN ARRAY[200,800,2000,3500,2300,800,300,80,20] END;
 PERFORM rpg.require(base IS NOT NULL AND luck>0,'invalid rarity input');
 FOR k IN 2..9 LOOP
  SELECT sum(x) INTO p FROM unnest(base[k:9]) x;
  q:=div(1000000000::numeric*luck*p,100::numeric*(10000-p)+luck*p)::bigint;
  q:=greatest(10-k,least(prev-1,q)); outw:=array_append(outw,prev-q); prev:=q;
 END LOOP;
 RETURN array_append(outw,prev);
END $$;
CREATE FUNCTION tycoon.pick(w bigint[],roll bigint) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE i integer;
BEGIN
 PERFORM rpg.require(roll>=0 AND cardinality(w)>0,'invalid selection');
 FOR i IN 1..cardinality(w) LOOP
  PERFORM rpg.require(w[i]>0,'invalid weight');
  IF roll<w[i] THEN RETURN i-1; END IF;
  roll:=roll-w[i];
 END LOOP;
 RAISE EXCEPTION 'out of bounds' USING ERRCODE='22023';
END $$;
CREATE FUNCTION tycoon.eligible(p jsonb,t integer,f integer,owned jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(jsonb_agg(e ORDER BY e->>'id'),'[]'::jsonb) FROM jsonb_array_elements(p->'entries') e
 WHERE e->>'tier'=p->'tiers'->>t AND e->>'family'=p->'families'->>f AND (e->>'repeat'<>'unique' OR NOT(owned?(e->>'id')))
$$;
CREATE FUNCTION tycoon.entry_weights(e jsonb) RETURNS bigint[] LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT array_agg((v->>'weight')::bigint ORDER BY ord) FROM jsonb_array_elements(e) WITH ORDINALITY x(v,ord)
$$;
-- Private testing-only System slice. Loaded after candidate/install.sql.
CREATE TABLE tycoon.catalog(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),doc jsonb NOT NULL);
INSERT INTO tycoon.catalog(doc) VALUES(:'catalog'::jsonb);
CREATE TABLE tycoon.origin(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),principal uuid NOT NULL REFERENCES rpg.entities(id),anchor timestamp without time zone NOT NULL,
 operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE TABLE tycoon.entitlement(
 id uuid PRIMARY KEY,principal uuid NOT NULL REFERENCES rpg.entities(id),class text NOT NULL CHECK(class IN ('standard','premium','supreme')),
 source_kind text NOT NULL,source_id uuid NOT NULL,ordinal integer NOT NULL CHECK(ordinal>0),tick bigint NOT NULL CHECK(tick>=0),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),UNIQUE(source_kind,source_id,ordinal)
);
CREATE INDEX entitlement_owner ON tycoon.entitlement(principal,tick,id);
CREATE INDEX entitlement_op ON tycoon.entitlement(operation_id);
CREATE TABLE tycoon.day_receipt(
 id uuid PRIMARY KEY,day_index bigint UNIQUE NOT NULL CHECK(day_index>0),local_date date UNIQUE NOT NULL,tick bigint UNIQUE NOT NULL,
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),luck numeric NOT NULL CHECK(luck>0),
 mission_draw uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),mission_issued boolean NOT NULL,days_since_issue integer NOT NULL CHECK(days_since_issue BETWEEN 0 AND 6),
 event_draw uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),kind_draw uuid UNIQUE REFERENCES rpg.draws(id),quality_draw uuid UNIQUE REFERENCES rpg.draws(id),
 attribute_draw uuid UNIQUE REFERENCES rpg.draws(id),fortune_draw uuid UNIQUE REFERENCES rpg.draws(id),
 event_kind integer CHECK(event_kind BETWEEN 1 AND 5),enhanced boolean NOT NULL,fortune text CHECK(fortune IN ('ordinary','permanent','temporary')),attribute_index integer CHECK(attribute_index BETWEEN 0 AND 7),
 CHECK((event_kind IS NULL)=(kind_draw IS NULL)),CHECK((event_kind IS NULL)=(quality_draw IS NULL))
);
CREATE INDEX day_op ON tycoon.day_receipt(operation_id);
CREATE TABLE tycoon.offers(
 id uuid PRIMARY KEY,day_id uuid NOT NULL REFERENCES tycoon.day_receipt(id),kind text NOT NULL,operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 UNIQUE(day_id,kind), CHECK(kind IN ('mission','discovery','resonance','service','temporary_fortune'))
);
CREATE TABLE tycoon.fortune_activation(
 day_id uuid PRIMARY KEY REFERENCES tycoon.day_receipt(id),tick bigint NOT NULL,expires_tick bigint NOT NULL CHECK(expires_tick=tick+10080),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE TABLE tycoon.reward_grant(
 credit_id uuid PRIMARY KEY REFERENCES tycoon.entitlement(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),tick bigint NOT NULL,
 class text NOT NULL,luck numeric NOT NULL,pool_digest text NOT NULL,config_digest text NOT NULL,owned jsonb NOT NULL,
 rarity_id uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),family_id uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),entry_draw_id uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),
 rarity_index bigint UNIQUE NOT NULL,entry_id text NOT NULL,quantity integer NOT NULL CHECK(quantity>0)
);
CREATE INDEX reward_owner_index ON tycoon.reward_grant(principal,rarity_index);
CREATE INDEX reward_op ON tycoon.reward_grant(operation_id);
CREATE FUNCTION tycoon.binary(n numeric,d numeric,luck numeric) RETURNS bigint LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(luck>0 AND n>0 AND n<d,'invalid favorable probability');
 RETURN greatest(1,least(999999999,div(1000000000::numeric*luck*n,100::numeric*(d-n)+luck*n)::bigint));
END $$;
CREATE FUNCTION tycoon.fortune_variant(luck numeric,roll bigint) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 WITH t AS (SELECT greatest(2,tycoon.binary(51,1000,luck)) AS tail,tycoon.binary(1,1000,luck) AS permanent)
 SELECT CASE WHEN roll<least(permanent,tail-1) THEN 'permanent' WHEN roll<tail THEN 'temporary' ELSE 'ordinary' END FROM t
$$;
CREATE FUNCTION tycoon.day_index(a timestamp without time zone,t bigint) RETURNS bigint LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT div(t::numeric+extract(hour FROM a)*60+extract(minute FROM a),1440)::bigint
$$;
CREATE FUNCTION tycoon.day_tick(a timestamp without time zone,d bigint) RETURNS bigint LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT (d::numeric*1440-extract(hour FROM a)*60-extract(minute FROM a))::bigint
$$;
CREATE FUNCTION tycoon.date_at(a timestamp without time zone,d bigint) RETURNS date LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT a::date+d::integer
$$;
-- The last daily event's permanent fortune applies only after its frozen draw.
CREATE FUNCTION tycoon.luck(at_tick bigint,exclude_day uuid DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT 100+25* (SELECT count(*) FROM tycoon.day_receipt d WHERE d.tick<=at_tick AND d.fortune='permanent' AND d.id IS DISTINCT FROM exclude_day)
 +50*(SELECT count(*) FROM tycoon.fortune_activation a WHERE a.tick<=at_tick AND at_tick<a.expires_tick)
$$;
CREATE FUNCTION tycoon.issue(ctx jsonb,p uuid,kind text,source uuid,ordinal integer,cls text) RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE id uuid:=tycoon.id_for(source,'entitlement:'||kind||':'||ordinal);
BEGIN
 INSERT INTO tycoon.entitlement VALUES(id,p,cls,kind,source,ordinal,rpg.uint(ctx->'tick'),(ctx->>'request_id')::uuid);
 RETURN id;
END $$;
CREATE FUNCTION tycoon.system_start(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid; a timestamp without time zone; n integer;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.system_start');
 PERFORM rpg.keys(d,'{}','{}');
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT (config#>>'{modules,tycoon,config,anchor}')::timestamp INTO STRICT a FROM rpg.installation;
 PERFORM rpg.require(rpg.uint(ctx->'tick')=0 AND NOT EXISTS(SELECT 1 FROM tycoon.origin),'one-time tick-zero System origin');
 INSERT INTO tycoon.origin(principal,anchor,operation_id) VALUES(p,a,(ctx->>'request_id')::uuid);
 FOR n IN 1..9 LOOP PERFORM tycoon.issue(ctx,p,'awakening',p,n,'standard'); END LOOP;
 RETURN jsonb_build_object('issued',9,'status','system_origin_only');
END $$;
CREATE FUNCTION tycoon.day_draw(ctx jsonb,source uuid,stream text,bound bigint) RETURNS jsonb LANGUAGE sql SET search_path=pg_catalog AS $$
 SELECT rpg.draw((ctx->>'request_id')::uuid,tycoon.id_for(source,stream),stream,source::text,bound,ctx->>'config_digest')
$$;
CREATE FUNCTION tycoon.daily(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE o tycoon.origin%ROWTYPE; n bigint; t bigint:=rpg.uint(ctx->'tick'); date_value date; id uuid; luck_value numeric; last_day bigint; gap integer; m jsonb; ev jsonb; k jsonb; q jsonb; a jsonb; f jsonb; mission boolean; kind integer; enhanced boolean:=false; fortune text; ai integer; op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.daily');
 PERFORM rpg.keys(d,'{}','{}');
 SELECT * INTO STRICT o FROM tycoon.origin;
 n:=tycoon.day_index(o.anchor,t); date_value:=tycoon.date_at(o.anchor,n);
 SELECT coalesce(max(day_index),0) INTO last_day FROM tycoon.day_receipt;
 PERFORM rpg.require(n=last_day+1 AND t=tycoon.day_tick(o.anchor,n),'daily cursor or boundary mismatch');
 -- Production period settlement is not yet integrated. Stop instead of crossing an unclosed month.
 PERFORM rpg.require(extract(day FROM date_value)<>1 OR EXISTS(SELECT 1 FROM tycoon.month_close WHERE month_start=(date_value-interval '1 month')::date),'month boundary requires period close');
 id:=tycoon.id_for(o.principal,'day:'||n); luck_value:=tycoon.luck(t,id);
 gap:=tycoon.mission_gap(last_day,t,(ctx->>'revision')::bigint);
 m:=tycoon.day_draw(ctx,id,'tycoon.mission',1000000000); mission:=gap>=7 OR (m->>'result')::bigint<300000000;
 ev:=tycoon.day_draw(ctx,id,'tycoon.system_event',1000000000);
 IF (ev->>'result')::bigint<tycoon.binary(10,100,luck_value) THEN
  k:=tycoon.day_draw(ctx,id,'tycoon.event_kind',100); kind:=tycoon.pick(ARRAY[30,25,20,15,10]::bigint[],(k->>'result')::bigint)+1;
  q:=tycoon.day_draw(ctx,id,'tycoon.event_quality',1000000000); enhanced:=(q->>'result')::bigint<tycoon.binary(10,100,luck_value);
  IF kind=2 THEN f:=tycoon.day_draw(ctx,id,'tycoon.fortune_variant',1000000000); fortune:=tycoon.fortune_variant(luck_value,(f->>'result')::bigint); END IF;
  IF kind=4 THEN a:=tycoon.day_draw(ctx,id,'tycoon.event_attribute',8); ai:=(a->>'result')::integer; END IF;
 END IF;
 INSERT INTO tycoon.day_receipt VALUES(id,n,date_value,t,op,luck_value,(m->>'id')::uuid,mission,CASE WHEN mission THEN 0 ELSE gap END,(ev->>'id')::uuid,(k->>'id')::uuid,(q->>'id')::uuid,(a->>'id')::uuid,(f->>'id')::uuid,kind,enhanced,fortune,ai);
 PERFORM tycoon.issue(ctx,o.principal,'daily',id,1,'standard');
 IF mission THEN INSERT INTO tycoon.offers VALUES(tycoon.id_for(id,'mission'),id,'mission',op); END IF;
 IF kind=1 THEN PERFORM tycoon.issue(ctx,o.principal,'event',id,1,'standard');
 ELSIF kind=2 THEN
  PERFORM tycoon.issue(ctx,o.principal,'event',id,1,'premium');
  IF fortune='temporary' THEN INSERT INTO tycoon.offers VALUES(tycoon.id_for(id,'temporary_fortune'),id,'temporary_fortune',op); END IF;
 ELSIF kind=3 THEN INSERT INTO tycoon.offers VALUES(tycoon.id_for(id,'discovery'),id,'discovery',op);
 ELSIF kind=4 THEN INSERT INTO tycoon.offers VALUES(tycoon.id_for(id,'resonance'),id,'resonance',op);
 ELSIF kind=5 THEN INSERT INTO tycoon.offers VALUES(tycoon.id_for(id,'service'),id,'service',op);
 END IF;
 IF enhanced THEN PERFORM tycoon.issue(ctx,o.principal,'event_quality',id,1,'premium'); END IF;
 RETURN jsonb_build_object('day_id',id,'day_index',n::text,'mission_pending',mission,'event_pending',kind IS NOT NULL);
END $$;
CREATE FUNCTION tycoon.activate_fortune(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE source_day uuid; t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.activate_fortune');
 PERFORM rpg.keys(d,ARRAY['day_id'],ARRAY['day_id']);
 source_day:=(d->>'day_id')::uuid;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.day_receipt WHERE day_receipt.id=source_day AND fortune='temporary' AND tick<=t),'no available fortune entitlement');
 INSERT INTO tycoon.fortune_activation VALUES(source_day,t,t+10080,(ctx->>'request_id')::uuid);
 RETURN jsonb_build_object('day_id',source_day,'expiry_tick',(t+10080)::text);
END $$;
CREATE FUNCTION tycoon.owned_before(p uuid,idx bigint) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(jsonb_agg(DISTINCT g.entry_id ORDER BY g.entry_id),'[]'::jsonb)
 FROM tycoon.reward_grant g CROSS JOIN tycoon.catalog c
 WHERE g.principal=p AND g.rarity_index<idx AND EXISTS(SELECT 1 FROM jsonb_array_elements(c.doc->'entries') e WHERE e->>'id'=g.entry_id AND e->>'repeat'='unique')
$$;
CREATE FUNCTION tycoon.draw(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c tycoon.entitlement%ROWTYPE; p jsonb; snapshot jsonb; rr jsonb; fr jsonb; er jsonb; elig jsonb; chosen jsonb; weights bigint[]; bound bigint; idx bigint; g tycoon.reward_grant%ROWTYPE; l numeric; t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.draw');
 PERFORM rpg.keys(d,ARRAY['credit_id'],ARRAY['credit_id']);
 SELECT * INTO STRICT c FROM tycoon.entitlement WHERE id=(d->>'credit_id')::uuid;
 PERFORM rpg.require(c.tick<=t AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant WHERE credit_id=c.id),'credit consumed or not yet issued');
 SELECT doc INTO STRICT p FROM tycoon.catalog;
 PERFORM rpg.require(ctx#>>'{module_config,pool_digest}'=rpg.digest(p),'catalog digest mismatch');
 SELECT next_index INTO STRICT idx FROM rpg.streams WHERE name='tycoon.rarity' FOR UPDATE;
 l:=tycoon.luck(t); snapshot:=tycoon.owned_before(c.principal,idx);
 rr:=tycoon.day_draw(ctx,c.id,'tycoon.rarity',1000000000);
 fr:=tycoon.day_draw(ctx,c.id,'tycoon.family',10000);
 elig:=tycoon.eligible(p,tycoon.pick(tycoon.rarity(c.class,l),(rr->>'result')::bigint),tycoon.pick(ARRAY[1300,1000,1400,1300,1200,1100,1000,900,800]::bigint[],(fr->>'result')::bigint),snapshot);
 weights:=tycoon.entry_weights(elig); SELECT sum(x) INTO bound FROM unnest(weights) x;
 er:=tycoon.day_draw(ctx,c.id,'tycoon.entry',bound); chosen:=elig->tycoon.pick(weights,(er->>'result')::bigint);
 INSERT INTO tycoon.reward_grant VALUES(c.id,c.principal,(ctx->>'request_id')::uuid,t,c.class,l,rpg.digest(p),ctx->>'config_digest',snapshot,(rr->>'id')::uuid,(fr->>'id')::uuid,(er->>'id')::uuid,idx,chosen->>'id',(chosen->>'quantity')::integer) RETURNING * INTO g;
 RETURN jsonb_build_object('credit_id',c.id,'grant_digest',rpg.digest(to_jsonb(g)),'delivery','pending','activation','not_activated');
END $$;
CREATE FUNCTION tycoon.read_draw(op uuid,source uuid,stream_name text,bound bigint,id uuid) RETURNS rpg.draws LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE d rpg.draws%ROWTYPE;
BEGIN
 SELECT * INTO STRICT d FROM rpg.draws WHERE rpg.draws.id=read_draw.id;
 PERFORM rpg.require(d.operation_id=op AND d.id=tycoon.id_for(source,stream_name) AND d.stream=stream_name AND d.upper_bound=bound AND d.purpose=source::text AND d.config_digest=(SELECT config_digest FROM rpg.installation),'nested draw mismatch');
 RETURN d;
END $$;
CREATE FUNCTION tycoon.check_credit(op uuid,p uuid,source_kind text,source_id uuid,ordinal integer,cls text,t bigint) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.entitlement e WHERE e.id=tycoon.id_for(check_credit.source_id,'entitlement:'||check_credit.source_kind||':'||check_credit.ordinal) AND e.operation_id=op AND e.principal=p AND e.source_kind=check_credit.source_kind AND e.source_id=check_credit.source_id AND e.ordinal=check_credit.ordinal AND e.class=cls AND e.tick=t),'issued credit mismatch');
END $$;
CREATE FUNCTION tycoon.system_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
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
  l:=tycoon.luck(d.tick,d.id); PERFORM rpg.require(l=d.luck,'daily frozen Luck mismatch');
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
  SELECT * INTO STRICT credit FROM tycoon.entitlement WHERE id=g.credit_id;
  PERFORM rpg.require(g.principal=credit.principal AND g.class=credit.class AND g.tick>=credit.tick AND g.luck=tycoon.luck(g.tick) AND g.pool_digest=rpg.digest(p) AND g.owned=tycoon.owned_before(g.principal,g.rarity_index),'grant frozen authority mismatch');
  a:=tycoon.read_draw(op,g.credit_id,'tycoon.rarity',1000000000,g.rarity_id); b:=tycoon.read_draw(op,g.credit_id,'tycoon.family',10000,g.family_id);
  PERFORM rpg.require(a.draw_index=g.rarity_index AND a.config_digest=g.config_digest,'rarity index mismatch');
  elig:=tycoon.eligible(p,tycoon.pick(tycoon.rarity(g.class,g.luck),a.result),tycoon.pick(ARRAY[1300,1000,1400,1300,1200,1100,1000,900,800]::bigint[],b.result),g.owned);
  w:=tycoon.entry_weights(elig); SELECT sum(i) INTO bound FROM unnest(w) i;
  c:=tycoon.read_draw(op,g.credit_id,'tycoon.entry',bound,g.entry_draw_id); chosen:=elig->tycoon.pick(w,c.result);
  PERFORM rpg.require(g.entry_id=chosen->>'id' AND g.quantity=(chosen->>'quantity')::integer,'grant outcome mismatch');
 END LOOP;
 PERFORM rpg.require(expected_credits+tycoon.progress_credit_count(op)+tycoon.mission_credit_count(op)+tycoon.milestone_credit_count(op)+tycoon.financial_credit_count(op)+tycoon.event_credit_count(op)=(SELECT count(*) FROM tycoon.entitlement WHERE operation_id=op) AND expected_offers=(SELECT count(*) FROM tycoon.offers WHERE operation_id=op),'unaccounted System issuance');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.fortune_activation x JOIN tycoon.day_receipt y ON y.id=x.day_id WHERE x.operation_id=op AND (y.fortune<>'temporary' OR x.tick<y.tick OR x.expires_tick<>x.tick+10080)),'fortune activation mismatch');
 -- Prohibit raw draws on private System streams: only receipt-linked draws are lawful.
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.draws x WHERE x.operation_id=op AND x.stream LIKE 'tycoon.%' AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt y WHERE y.operation_id=op AND x.id IN (y.mission_draw,y.event_draw,y.kind_draw,y.quality_draw,y.attribute_draw,y.fortune_draw)) AND NOT EXISTS(SELECT 1 FROM tycoon.reward_grant y WHERE y.operation_id=op AND x.id IN (y.rarity_id,y.family_id,y.entry_draw_id)) AND NOT tycoon.mission_draw_link(op,x.id) AND NOT tycoon.world_draw_link(op,x.id) AND NOT tycoon.conflict_draw_link(op,x.id) AND NOT tycoon.risk_draw_link(op,x.id)),'unlinked System draw');
 RETURN jsonb_build_object('status','ok','origin',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.origin x WHERE operation_id=op)),'days',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day_index),'[]') FROM tycoon.day_receipt x WHERE operation_id=op)),'credits',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.entitlement x WHERE operation_id=op)),'offers',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.offers x WHERE operation_id=op)),'grants',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.credit_id),'[]') FROM tycoon.reward_grant x WHERE operation_id=op)),'fortune',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day_id),'[]') FROM tycoon.fortune_activation x WHERE operation_id=op)));
END $$;
-- Finance verifier retained byte-for-byte apart from function name. One registered verifier combines both.
CREATE FUNCTION tycoon.verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f jsonb; s jsonb; p jsonb; x jsonb; y jsonb;
BEGIN
 f:=tycoon.finance_verify(ctx,args); s:=tycoon.system_verify(ctx,args); p:=tycoon.period_verify(ctx,args); x:=tycoon.progress_verify(ctx,args); y:=tycoon.reward_verify(ctx,args);
 PERFORM rpg.require(f->>'status'='ok' AND s->>'status'='ok' AND p->>'status'='ok' AND x->>'status'='ok' AND y->>'status'='ok','candidate module verification');
 RETURN jsonb_build_object('status','ok','finance',f,'system',s,'period',p,'progress',x,'reward',y);
END $$;
CREATE OR REPLACE FUNCTION tycoon.validate(ctx jsonb,cfg jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p jsonb; a timestamp without time zone;
BEGIN
 PERFORM rpg.keys(cfg,ARRAY['mode','anchor','pool_digest','base_attributes','adapter_digest','genesis_required'],ARRAY['mode','anchor','pool_digest','base_attributes','adapter_digest']);
 PERFORM rpg.require(NOT(cfg?'genesis_required') OR jsonb_typeof(cfg->'genesis_required')='boolean','strict genesis profile flag must be boolean');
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
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['catalog','origin','entitlement','day_receipt','offers','fortune_activation','reward_grant'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES
 ('tycoon.system_start','tycoon','tycoon.system_start(jsonb,jsonb)'),
 ('tycoon.daily','tycoon','tycoon.daily(jsonb,jsonb)'),
 ('tycoon.draw','tycoon','tycoon.draw(jsonb,jsonb)'),
 ('tycoon.activate_fortune','tycoon','tycoon.activate_fortune(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
