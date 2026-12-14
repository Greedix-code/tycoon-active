-- Testing-only natural progression and first-attainment achievement/evolution slice.
CREATE TABLE tycoon.progress_origin(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),principal uuid NOT NULL REFERENCES rpg.entities(id),attributes jsonb NOT NULL,
 operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE TABLE tycoon.skill_registry(
 id uuid PRIMARY KEY REFERENCES rpg.records(id),principal uuid NOT NULL REFERENCES rpg.entities(id),canonical_key text NOT NULL UNIQUE,
 operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE TABLE tycoon.activity(
 source_id uuid PRIMARY KEY REFERENCES rpg.events(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 revision bigint NOT NULL,principal uuid NOT NULL REFERENCES rpg.entities(id),kind text NOT NULL CHECK(kind IN ('training','learning')),
 from_tick bigint NOT NULL,to_tick bigint NOT NULL,engaged bigint NOT NULL,targets jsonb NOT NULL,compatibility_id uuid REFERENCES rpg.records(id),
 input jsonb NOT NULL,numerator numeric NOT NULL CHECK(numerator>0), CHECK(from_tick>=0 AND to_tick>from_tick AND engaged>0 AND engaged<=to_tick-from_tick)
);
CREATE INDEX activity_interval ON tycoon.activity(kind,from_tick,to_tick);
CREATE TABLE tycoon.progress_entry(
 source_id uuid NOT NULL REFERENCES tycoon.activity(source_id),kind text NOT NULL CHECK(kind IN ('training','learning')),target text NOT NULL,
 revision bigint NOT NULL,to_tick bigint NOT NULL,numerator numeric NOT NULL CHECK(numerator>0),
 work_before numeric NOT NULL CHECK(work_before>=0),work_after numeric NOT NULL CHECK(work_after>=work_before),
 base_gain_fixed numeric NOT NULL CHECK(base_gain_fixed>=0),
 PRIMARY KEY(source_id,target)
);
CREATE INDEX progress_target ON tycoon.progress_entry(kind,target,revision,to_tick);
CREATE TABLE tycoon.mastery_achievement(
 id uuid PRIMARY KEY,skill_id uuid NOT NULL REFERENCES tycoon.skill_registry(id),rank integer NOT NULL CHECK(rank BETWEEN 3 AND 9),
 activity_id uuid NOT NULL REFERENCES tycoon.activity(source_id),operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 revision bigint NOT NULL,ap numeric NOT NULL CHECK(ap>0),UNIQUE(skill_id,rank)
);
CREATE INDEX achievement_revision ON tycoon.mastery_achievement(revision);
CREATE TABLE tycoon.evolution_grant(
 stage integer PRIMARY KEY CHECK(stage>=2),id uuid NOT NULL UNIQUE,threshold numeric NOT NULL CHECK(threshold>0),
 package_code text NOT NULL,frontier integer NOT NULL CHECK(frontier>=0),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL
);
CREATE FUNCTION tycoon.isqrt(n numeric) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE x numeric; y numeric;
BEGIN
 PERFORM rpg.require(n>=0 AND n=trunc(n),'integer square root');
 IF n<2 THEN RETURN n; END IF;
 x:=power(10::numeric,ceil(length(trunc(n)::text)::numeric/2));
 LOOP
  y:=div(x+div(n,x),2);
  IF y>=x THEN RETURN x; END IF;
  x:=y;
 END LOOP;
END $$;
CREATE FUNCTION tycoon.factor(p jsonb) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE n numeric:=tycoon.decimal(p);
BEGIN
 PERFORM rpg.require(n>0 AND scale(n)<=12,'invalid exact factor');
 RETURN n;
END $$;
CREATE FUNCTION tycoon.validate_attributes(v jsonb) RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE attr text;
BEGIN
 PERFORM rpg.keys(v,ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA','LUCK'],ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA','LUCK']);
 FOREACH attr IN ARRAY ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA','LUCK'] LOOP PERFORM tycoon.factor(v->attr); END LOOP;
 PERFORM rpg.require(tycoon.decimal(v->'LUCK')=100,'ordinary independent Luck origin');
END $$;
CREATE FUNCTION tycoon.progress_start(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid; a jsonb;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.progress_start'); PERFORM rpg.keys(d,'{}','{}');
 SELECT principal INTO STRICT p FROM tycoon.origin;
 SELECT config#>'{modules,tycoon,config,base_attributes}' INTO STRICT a FROM rpg.installation;
 PERFORM tycoon.validate_attributes(a);
 PERFORM rpg.require(rpg.uint(ctx->'tick')=0 AND NOT EXISTS(SELECT 1 FROM tycoon.progress_origin),'one-time progression origin');
 INSERT INTO tycoon.progress_origin VALUES(true,p,a,(ctx->>'request_id')::uuid);
 RETURN jsonb_build_object('status','progression_origin_only');
END $$;
CREATE FUNCTION tycoon.register_skill(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid; r rpg.records%ROWTYPE; k text;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.register_skill'); PERFORM rpg.keys(d,ARRAY['skill_id'],ARRAY['skill_id']);
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 r:=tycoon.private_record((d->>'skill_id')::uuid,'tycoon.skill');
 PERFORM rpg.keys(r.data,ARRAY['canonical_key','discipline','scope','basis'],ARRAY['canonical_key','discipline','scope','basis']);
 k:=r.data->>'canonical_key'; PERFORM rpg.nonempty(r.data->>'discipline'); PERFORM rpg.nonempty(r.data->>'scope'); PERFORM rpg.nonempty(r.data->>'basis');
 PERFORM rpg.require(r.entity_id=p AND k~'^[a-z][a-z0-9_.-]{0,127}$','invalid skill identity');
 INSERT INTO tycoon.skill_registry VALUES(r.id,p,k,(ctx->>'request_id')::uuid);
 RETURN jsonb_build_object('skill_id',r.id);
END $$;
CREATE FUNCTION tycoon.work_fixed(kind text,numerator numeric) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(kind IN ('training','learning') AND numerator>=0,'invalid work');
 RETURN div(numerator*1000000000000::numeric,CASE WHEN kind='training' THEN 60 ELSE 12000 END);
END $$;
CREATE FUNCTION tycoon.prior_numerator(kind text,target text,rev bigint,through_tick bigint DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(sum(e.numerator),0) FROM tycoon.progress_entry e WHERE e.kind=prior_numerator.kind AND e.target=prior_numerator.target AND e.revision<rev AND (through_tick IS NULL OR e.to_tick<=through_tick)
$$;
CREATE FUNCTION tycoon.attribute_at(attr text,rev bigint,through_tick bigint) RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE b numeric; w numeric;
BEGIN
 IF attr='LUCK' THEN RETURN tycoon.luck(through_tick); END IF;
 PERFORM rpg.require(attr=ANY(ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA']),'unknown attribute');
 SELECT tycoon.decimal(attributes->attr) INTO STRICT b FROM tycoon.progress_origin;
 w:=tycoon.work_fixed('training',tycoon.prior_numerator('training',attr,rev,through_tick));
 RETURN (b+tycoon.isqrt(div(w*1000000000000::numeric,10))/1000000000000::numeric+tycoon.effect_total('base',attr,'add',rev,through_tick))*tycoon.effect_total('modifier',attr,'multiply',rev,through_tick);
END $$;
CREATE FUNCTION tycoon.rank_at(w numeric) RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE rank_value integer:=0; t numeric:=1000000000000;
BEGIN
 PERFORM rpg.require(w>=0,'negative mastery work');
 WHILE rank_value<9 AND w>=t LOOP rank_value:=rank_value+1; t:=t*10; END LOOP;
 RETURN rank_value;
END $$;
CREATE FUNCTION tycoon.activity_numerator(v jsonb,rev bigint) RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE n numeric; kind_value text; start_tick bigint; i numeric; c numeric; quality numeric; experience numeric;
BEGIN
 kind_value:=v->>'kind'; n:=rpg.uint(v->'engaged'); start_tick:=rpg.uint(v->'from_tick');
 IF kind_value='training' THEN RETURN n*tycoon.factor(v->'intensity')*tycoon.factor(v->'talent')*tycoon.factor(v->'method_factor'); END IF;
 PERFORM rpg.require(kind_value='learning','unsupported activity kind');
 i:=tycoon.attribute_at('INT',rev,start_tick); c:=tycoon.attribute_at('COM',rev,start_tick);
 quality:=tycoon.factor(v->'source_quality'); experience:=tycoon.factor(v->'experience');
 PERFORM rpg.require(quality IN (1,3,10,100) AND experience IN (0.5,1,2,5),'invalid learning source or experience');
 RETURN n*(i+c)*tycoon.factor(v->'talent')*quality*experience*tycoon.effect_total('affinity','learning','multiply',rev,start_tick);
END $$;
CREATE FUNCTION tycoon.achievement_terms(rank_value integer) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE ap numeric; cls text; n integer;
BEGIN
 PERFORM rpg.require(rank_value BETWEEN 3 AND 9,'invalid mastery threshold');
 ap:=(ARRAY[1,3,9,27,81,243,243]::numeric[])[rank_value-2];
 cls:=(ARRAY['standard','standard','premium','premium','supreme','supreme','supreme'])[rank_value-2];
 n:=(ARRAY[1,3,1,3,1,3,3])[rank_value-2];
 RETURN jsonb_build_object('ap',ap::text,'class',cls,'credits',n);
END $$;
CREATE FUNCTION tycoon.evolution_terms(stage_value integer) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE threshold numeric; cls text; n integer; package text; frontier_value integer:=0; k integer;
BEGIN
 PERFORM rpg.require(stage_value>=2,'invalid evolution stage');
 IF stage_value<=6 THEN
  threshold:=(ARRAY[9,27,81,162,324]::numeric[])[stage_value-1];
  cls:=(ARRAY['standard','premium','premium','supreme','supreme'])[stage_value-1];
  n:=(ARRAY[3,1,3,1,3])[stage_value-1]; package:='S'||stage_value;
 ELSE
  threshold:=324; FOR k IN 7..stage_value LOOP threshold:=threshold*2; END LOOP;
  cls:='supreme'; n:=1; package:='frontier:'||((stage_value-7)%5); frontier_value:=(stage_value-7)/5+1;
 END IF;
 RETURN jsonb_build_object('threshold',threshold::text,'class',cls,'credits',n,'package',package,'frontier',frontier_value);
END $$;
CREATE FUNCTION tycoon.settle_mastery(ctx jsonb,p uuid,skill uuid,source uuid,old_work numeric,new_work numeric,activation_ref uuid DEFAULT NULL) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE rank_value integer; terms jsonb; id uuid; n integer; total numeric; stage_value integer; rev bigint:=(ctx->>'revision')::bigint; op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 FOR rank_value IN greatest(3,tycoon.rank_at(old_work)+1)..tycoon.rank_at(new_work) LOOP
  terms:=tycoon.achievement_terms(rank_value); id:=tycoon.id_for(skill,'mastery:'||rank_value);
  INSERT INTO tycoon.mastery_achievement(id,skill_id,rank,activity_id,operation_id,revision,ap,activation_id) VALUES(id,skill,rank_value,CASE WHEN activation_ref IS NULL THEN source ELSE NULL END,op,rev,(terms->>'ap')::numeric,activation_ref);
  FOR n IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.issue(ctx,p,'mastery_achievement',id,n,terms->>'class'); END LOOP;
 END LOOP;
 SELECT coalesce(sum(ap),0) INTO total FROM tycoon.mastery_achievement;
 SELECT coalesce(max(stage),1)+1 INTO stage_value FROM tycoon.evolution_grant;
 LOOP
  terms:=tycoon.evolution_terms(stage_value); EXIT WHEN total<(terms->>'threshold')::numeric;
  id:=tycoon.id_for(p,'evolution:'||stage_value);
  INSERT INTO tycoon.evolution_grant VALUES(stage_value,id,(terms->>'threshold')::numeric,terms->>'package',(terms->>'frontier')::integer,op,rev);
  FOR n IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.issue(ctx,p,'evolution',id,n,terms->>'class'); END LOOP;
  stage_value:=stage_value+1;
 END LOOP;
END $$;
CREATE FUNCTION tycoon.progress(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE e rpg.events%ROWTYPE; p uuid; v jsonb; kind_value text; start_value bigint; end_value bigint; engaged_value bigint; targets text[]; target_value text; compat uuid; proof rpg.records%ROWTYPE; n numeric; before_n numeric; before_w numeric; after_w numeric; gain numeric; rev bigint:=(ctx->>'revision')::bigint; op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.progress'); PERFORM rpg.keys(d,ARRAY['activity_id'],ARRAY['activity_id']);
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 SELECT * INTO STRICT e FROM rpg.events WHERE id=(d->>'activity_id')::uuid AND type='tycoon.activity_fact' AND visibility='private';
 v:=e.data; kind_value:=v->>'kind';
 PERFORM rpg.keys(v,ARRAY['principal','kind','targets','from_tick','to_tick','engaged','talent','intensity','method_factor','source_quality','experience','compatibility','provenance'],ARRAY['principal','kind','targets','from_tick','to_tick','engaged','talent','compatibility','provenance']);
 PERFORM rpg.nonempty(v->>'provenance'); targets:=rpg.text_array(v->'targets');
 start_value:=rpg.uint(v->'from_tick'); end_value:=rpg.uint(v->'to_tick'); engaged_value:=rpg.uint(v->'engaged'); compat:=nullif(v->>'compatibility','')::uuid;
 PERFORM rpg.require((v->>'principal')::uuid=p AND end_value=e.tick AND end_value=rpg.uint(ctx->'tick') AND start_value<end_value AND engaged_value>0 AND engaged_value<=end_value-start_value AND cardinality(targets)>0,'actual activity interval mismatch');
 IF kind_value='training' THEN
  PERFORM rpg.require(v?&ARRAY['intensity','method_factor'] AND NOT(v?'source_quality' OR v?'experience') AND ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA']@>targets,'invalid training targets or factors');
 ELSIF kind_value='learning' THEN
  PERFORM rpg.require(v?&ARRAY['source_quality','experience'] AND NOT(v?'intensity' OR v?'method_factor') AND cardinality(targets)=1 AND EXISTS(SELECT 1 FROM tycoon.skill_registry WHERE id=targets[1]::uuid AND principal=p),'unknown learning skill or factors');
 ELSE RAISE EXCEPTION 'unsupported activity kind' USING ERRCODE='22023'; END IF;
 IF compat IS NOT NULL THEN
  proof:=tycoon.private_record(compat,'tycoon.activity_compatibility');
  PERFORM rpg.keys(proof.data,ARRAY['kinds','basis'],ARRAY['kinds','basis']); PERFORM rpg.nonempty(proof.data->>'basis');
  PERFORM rpg.require(proof.entity_id=p AND rpg.text_array(proof.data->'kinds')@>ARRAY['training','learning'],'unsupported compatibility evidence');
 END IF;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.activity a WHERE a.from_tick<end_value AND start_value<a.to_tick AND (a.kind=kind_value OR compat IS NULL OR a.compatibility_id IS DISTINCT FROM compat)),'overlapping or incompatible activity');
 n:=tycoon.activity_numerator(v,rev); PERFORM rpg.require(n>0,'no meaningful engaged work');
 INSERT INTO tycoon.activity VALUES(e.id,op,rev,p,kind_value,start_value,end_value,engaged_value,to_jsonb(targets),compat,v,n);
 FOREACH target_value IN ARRAY targets LOOP
  before_n:=tycoon.prior_numerator(kind_value,target_value,rev);
  before_w:=tycoon.work_fixed(kind_value,before_n); after_w:=tycoon.work_fixed(kind_value,before_n+n);
  gain:=CASE WHEN kind_value='training' THEN tycoon.isqrt(div(after_w*1000000000000::numeric,10))-tycoon.isqrt(div(before_w*1000000000000::numeric,10)) ELSE 0 END;
  INSERT INTO tycoon.progress_entry VALUES(e.id,kind_value,target_value,rev,end_value,n,before_w,after_w,gain);
  IF kind_value='learning' THEN PERFORM tycoon.settle_mastery(ctx,p,target_value::uuid,e.id,before_w,after_w); END IF;
 END LOOP;
 RETURN jsonb_build_object('activity_id',e.id,'targets',cardinality(targets),'status','recorded');
END $$;
CREATE FUNCTION tycoon.progress_credit_count(op uuid) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT count(*)::integer FROM tycoon.entitlement WHERE operation_id=op AND source_kind IN ('mastery_achievement','evolution')
$$;
CREATE FUNCTION tycoon.progress_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; a tycoon.activity%ROWTYPE; pe tycoon.progress_entry%ROWTYPE; ma tycoon.mastery_achievement%ROWTYPE; ev tycoon.evolution_grant%ROWTYPE; fact rpg.events%ROWTYPE; p uuid; n numeric; before_n numeric; bw numeric; aw numeric; gain numeric; terms jsonb; rank_value integer; ordinal_value integer; prior_ap numeric; after_ap numeric; stage_value integer; expected_credits integer:=0; expected_achievements integer:=0; expected_evolutions integer:=0; mw record; ra record; map jsonb; reward_tick bigint;
BEGIN
 SELECT principal INTO p FROM tycoon.progress_origin;
 FOR a IN SELECT * FROM tycoon.activity WHERE operation_id=op LOOP
  SELECT * INTO STRICT fact FROM rpg.events WHERE id=a.source_id;
  PERFORM rpg.require(fact.type='tycoon.activity_fact' AND fact.visibility='private' AND fact.tick=a.to_tick AND fact.data=a.input AND a.principal=p AND a.revision=rev AND a.kind=a.input->>'kind' AND a.targets=a.input->'targets' AND a.from_tick=rpg.uint(a.input->'from_tick') AND a.to_tick=rpg.uint(a.input->'to_tick') AND a.engaged=rpg.uint(a.input->'engaged'),'activity source mismatch');
  n:=tycoon.activity_numerator(a.input,rev);
  PERFORM rpg.require(n=a.numerator AND (SELECT count(*) FROM tycoon.progress_entry WHERE source_id=a.source_id)=jsonb_array_length(a.targets),'activity calculation or coverage mismatch');
  FOR pe IN SELECT * FROM tycoon.progress_entry WHERE source_id=a.source_id LOOP
   before_n:=tycoon.prior_numerator(a.kind,pe.target,rev); bw:=tycoon.work_fixed(a.kind,before_n); aw:=tycoon.work_fixed(a.kind,before_n+n);
   gain:=CASE WHEN a.kind='training' THEN tycoon.isqrt(div(aw*1000000000000::numeric,10))-tycoon.isqrt(div(bw*1000000000000::numeric,10)) ELSE 0 END;
   PERFORM rpg.require(a.targets?pe.target AND pe.kind=a.kind AND pe.revision=rev AND pe.to_tick=a.to_tick AND pe.numerator=n AND pe.work_before=bw AND pe.work_after=aw AND pe.base_gain_fixed=gain,'progress calculation mismatch');
   IF a.kind='learning' THEN
    FOR rank_value IN greatest(3,tycoon.rank_at(bw)+1)..tycoon.rank_at(aw) LOOP
     terms:=tycoon.achievement_terms(rank_value);
     SELECT * INTO STRICT ma FROM tycoon.mastery_achievement m WHERE m.id=tycoon.id_for(pe.target::uuid,'mastery:'||rank_value);
     PERFORM rpg.require(ma.skill_id=pe.target::uuid AND ma.rank=rank_value AND ma.activity_id=a.source_id AND ma.operation_id=op AND ma.revision=rev AND ma.ap=(terms->>'ap')::numeric,'mastery achievement mismatch');
     FOR ordinal_value IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'mastery_achievement',ma.id,ordinal_value,terms->>'class',a.to_tick); expected_credits:=expected_credits+1; END LOOP;
     expected_achievements:=expected_achievements+1;
    END LOOP;
   END IF;
  END LOOP;
 END LOOP;
 FOR mw IN SELECT x.* FROM tycoon.mastery_award x JOIN tycoon.reward_activation y ON y.id=x.activation_id WHERE y.operation_id=op LOOP
  SELECT * INTO STRICT ra FROM tycoon.reward_activation WHERE id=mw.activation_id;
  map:=tycoon.adapter_for(ra.entry_id);
  before_n:=tycoon.prior_numerator('learning',mw.skill_id::text,rev);
  n:=greatest(0,power(10::numeric,(map->>'minimum_rank')::integer-1)*12000-before_n);
  bw:=tycoon.work_fixed('learning',before_n); aw:=tycoon.work_fixed('learning',before_n+n);
  PERFORM rpg.require(mw.numerator=n AND mw.work_before=bw AND mw.work_after=aw AND mw.revision=rev AND mw.skill_id=ra.skill_id AND mw.tick=ra.tick,'reward mastery calculation mismatch');
  FOR rank_value IN greatest(3,tycoon.rank_at(bw)+1)..tycoon.rank_at(aw) LOOP
   terms:=tycoon.achievement_terms(rank_value);
   SELECT * INTO STRICT ma FROM tycoon.mastery_achievement m WHERE m.id=tycoon.id_for(mw.skill_id,'mastery:'||rank_value);
   PERFORM rpg.require(ma.skill_id=mw.skill_id AND ma.rank=rank_value AND ma.activation_id=ra.id AND ma.activity_id IS NULL AND ma.operation_id=op AND ma.revision=rev AND ma.ap=(terms->>'ap')::numeric,'reward mastery achievement mismatch');
   FOR ordinal_value IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'mastery_achievement',ma.id,ordinal_value,terms->>'class',mw.tick); expected_credits:=expected_credits+1; END LOOP;
   expected_achievements:=expected_achievements+1;
  END LOOP;
 END LOOP;
 SELECT coalesce(sum(ap),0) INTO prior_ap FROM tycoon.mastery_achievement WHERE revision<rev;
 SELECT coalesce(sum(ap),0) INTO after_ap FROM tycoon.mastery_achievement WHERE revision<=rev;
 SELECT coalesce(max(stage),1)+1 INTO stage_value FROM tycoon.evolution_grant WHERE revision<rev;
 LOOP
  terms:=tycoon.evolution_terms(stage_value); EXIT WHEN after_ap<(terms->>'threshold')::numeric;
  PERFORM rpg.require(prior_ap<(terms->>'threshold')::numeric,'missing historical evolution');
  SELECT * INTO STRICT ev FROM tycoon.evolution_grant WHERE stage=stage_value;
  PERFORM rpg.require(ev.id=tycoon.id_for(p,'evolution:'||stage_value) AND ev.threshold=(terms->>'threshold')::numeric AND ev.package_code=terms->>'package' AND ev.frontier=(terms->>'frontier')::integer AND ev.operation_id=op AND ev.revision=rev,'evolution package mismatch');
  SELECT to_tick INTO reward_tick FROM tycoon.activity WHERE operation_id=op;
  IF NOT FOUND THEN SELECT tick INTO STRICT reward_tick FROM tycoon.reward_activation WHERE operation_id=op; END IF;
  FOR ordinal_value IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'evolution',ev.id,ordinal_value,terms->>'class',reward_tick); expected_credits:=expected_credits+1; END LOOP;
  expected_evolutions:=expected_evolutions+1; stage_value:=stage_value+1;
 END LOOP;
 PERFORM rpg.require(expected_credits=tycoon.progress_credit_count(op) AND expected_achievements=(SELECT count(*) FROM tycoon.mastery_achievement WHERE operation_id=op) AND expected_evolutions=(SELECT count(*) FROM tycoon.evolution_grant WHERE operation_id=op),'unaccounted progression grants');
 RETURN jsonb_build_object('status','ok','origin',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.progress_origin x WHERE operation_id=op)),'skills',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.skill_registry x WHERE operation_id=op)),'activity',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.activity x WHERE operation_id=op)),'progress',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.target),'[]') FROM tycoon.progress_entry x JOIN tycoon.activity y USING(source_id) WHERE y.operation_id=op)),'achievements',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.mastery_achievement x WHERE operation_id=op)),'evolution',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.stage),'[]') FROM tycoon.evolution_grant x WHERE operation_id=op)));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['progress_origin','skill_registry','activity','progress_entry','mastery_achievement','evolution_grant'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES
 ('tycoon.progress_start','tycoon','tycoon.progress_start(jsonb,jsonb)'),
 ('tycoon.register_skill','tycoon','tycoon.register_skill(jsonb,jsonb)'),
 ('tycoon.progress','tycoon','tycoon.progress(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
