-- Phase 9D: append-only, testing-only cultivation authority.
-- Work numerators retain exact fractional residuals (denominator 12000).
-- Qi quantities retain exact fractional residuals (denominator 480).
CREATE TABLE tycoon.cultivation_method(
 id uuid PRIMARY KEY REFERENCES rpg.records(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 terms jsonb NOT NULL,operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL
);
CREATE TABLE tycoon.cultivation_step(
 source_id uuid PRIMARY KEY REFERENCES rpg.events(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 revision bigint NOT NULL UNIQUE,principal uuid NOT NULL REFERENCES rpg.entities(id),
 kind text NOT NULL,method_id uuid NOT NULL REFERENCES tycoon.cultivation_method(id),
 from_tick bigint NOT NULL,to_tick bigint NOT NULL,compatibility_id uuid REFERENCES rpg.records(id),
 preparation_id uuid UNIQUE REFERENCES rpg.events(id),reward_activation_id uuid UNIQUE REFERENCES tycoon.reward_activation(id),
 input jsonb NOT NULL,before_state jsonb NOT NULL,after_state jsonb NOT NULL,
 CHECK(from_tick>=0 AND to_tick>=from_tick)
);
CREATE INDEX cultivation_step_time ON tycoon.cultivation_step(to_tick,revision);
CREATE FUNCTION tycoon.cultivation_empty() RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT '{"realm":0,"stage":0,"foundation":1,"method_id":"","work_n":"0","refine_n":"0","purify_n":"0","qi_n":"0"}'::jsonb
$$;
CREATE FUNCTION tycoon.cultivation_at(rev bigint,t bigint) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT after_state FROM tycoon.cultivation_step WHERE revision<rev AND to_tick<=t ORDER BY revision DESC LIMIT 1),tycoon.cultivation_empty())
$$;
CREATE FUNCTION tycoon.cultivation_factor(r integer,s integer,attr text) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE p numeric;
BEGIN
 PERFORM rpg.require((r=0 AND s=0 OR r>0 AND s BETWEEN 1 AND 10) AND attr=ANY(ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA','LUCK']),'invalid cultivation attribute state');
 IF r=0 OR attr='LUCK' THEN RETURN 1; END IF;
 IF r=1 THEN RETURN CASE WHEN attr IN ('STR','AGI','CON') THEN 1+s/5.0 ELSE 1 END; END IF;
 IF r=2 THEN
  p:=3*(1+s/5.0);
  RETURN CASE WHEN attr IN ('STR','AGI','CON') THEN p ELSE 1+(p-1)*s/10.0 END;
 END IF;
 RETURN 9*power(4::numeric,r-2)*(1+(s-1)/5.0);
END $$;
CREATE FUNCTION tycoon.foundation_factor(g numeric) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(g>=0 AND g=trunc(g),'invalid foundation grade');
 RETURN CASE g WHEN 0 THEN .65 WHEN 1 THEN 1 WHEN 2 THEN 1.5 WHEN 3 THEN 2.5 ELSE 5+g-4 END;
END $$;
CREATE FUNCTION tycoon.stage_work_n(r integer) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(r>0,'no realm work threshold before initiation');
 RETURN 1200000*power(10::numeric,r-1);
END $$;
CREATE FUNCTION tycoon.method_terms(v jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE k text; n numeric; mn bigint; mx bigint;
BEGIN
 PERFORM rpg.keys(v,ARRAY['efficiency','capacity','recovery','purification','passive_fraction','min_realm','max_realm','basis'],ARRAY['efficiency','capacity','recovery','purification','passive_fraction','min_realm','max_realm','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 FOREACH k IN ARRAY ARRAY['efficiency','capacity'] LOOP PERFORM tycoon.factor(v->k); END LOOP;
 FOREACH k IN ARRAY ARRAY['recovery','purification','passive_fraction'] LOOP
  n:=tycoon.decimal(v->k); PERFORM rpg.require(scale(n)<=12 AND (k<>'passive_fraction' OR n<=1),'invalid method fraction');
 END LOOP;
 mn:=rpg.uint(v->'min_realm'); mx:=rpg.uint(v->'max_realm');
 PERFORM rpg.require(mn>=1 AND (mx=0 OR mx>=mn),'invalid known method scope');
 RETURN v;
END $$;
CREATE FUNCTION tycoon.register_method(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE; p uuid; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.register_method'); PERFORM rpg.keys(d,ARRAY['method_id'],ARRAY['method_id']);
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 r:=tycoon.private_record((d->>'method_id')::uuid,'tycoon.cultivation_method');
 PERFORM rpg.require(r.entity_id=p,'actual known method for principal required');
 INSERT INTO tycoon.cultivation_method VALUES(r.id,p,tycoon.method_terms(r.data),op,rev);
 RETURN jsonb_build_object('method_id',r.id,'status','registered');
END $$;
CREATE FUNCTION tycoon.qi_capacity(s jsonb,method jsonb,modifier numeric) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE r integer:=(s->>'realm')::integer;
BEGIN
 IF r<2 THEN RETURN 0; END IF;
 PERFORM rpg.require(modifier>0,'invalid Qi capacity modifier');
 RETURN 100*power(10::numeric,r-2)*(s->>'stage')::integer*tycoon.foundation_factor((s->>'foundation')::numeric)*tycoon.factor(method->'capacity')*modifier;
END $$;
CREATE FUNCTION tycoon.cultivation_projection(rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s jsonb:=tycoon.cultivation_at(rev,t); m jsonb; cap numeric; purity numeric; qty numeric;
BEGIN
 SELECT terms INTO m FROM tycoon.cultivation_method WHERE id=nullif(s->>'method_id','')::uuid;
 cap:=tycoon.qi_capacity(s,m,tycoon.effect_total('modifier','qi_capacity','multiply',rev,t));
 qty:=trunc((s->>'qi_n')::numeric/480,12);
 purity:=(1+trunc((s->>'purify_n')::numeric/12000000,12)+tycoon.effect_total('base','qi_purity','add',rev,t))*tycoon.effect_total('modifier','qi_purity','multiply',rev,t);
 RETURN s||jsonb_build_object('quantity',qty::text,'capacity',cap::text,'purity',purity::text,'effective_qi',(qty*purity)::text);
END $$;
-- Deterministic transition from a private actual fact, immutable prior state and known method.
-- Risky major attempts are intentionally blocked until their dedicated outcome adapter is implemented.
CREATE FUNCTION tycoon.cultivation_calculate(v jsonb,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE p uuid; k text:=v->>'kind'; d jsonb:=v->'details'; start_value bigint; end_value bigint; engaged bigint;
 m tycoon.cultivation_method%ROWTYPE; b jsonb; a jsonb; old_m jsonb; r integer; s integer; g numeric;
 w numeric; refine_n numeric; pure_n numeric; qi_n numeric; threshold numeric; gain numeric:=0; advance_count integer;
 method_ref uuid; compat uuid; prep uuid; reward uuid; prep_row rpg.events%ROWTYPE; prep_n numeric:=0; density numeric;
 cap numeric; old_cap numeric; cap_mod numeric; insight numeric; stability numeric; scope_value numeric; old_grade numeric;
 prior_tick bigint; spend numeric; mode_value text; proof rpg.records%ROWTYPE;
BEGIN
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 PERFORM rpg.keys(v,ARRAY['principal','kind','method_id','from_tick','to_tick','engaged','details','basis','compatibility'],ARRAY['principal','kind','method_id','from_tick','to_tick','engaged','details','basis','compatibility']);
 PERFORM rpg.nonempty(v->>'basis');
 IF k='risk_breakthrough' THEN RETURN tycoon.risk_calculation(v,rev,t);END IF;
 start_value:=rpg.uint(v->'from_tick'); end_value:=rpg.uint(v->'to_tick'); engaged:=rpg.uint(v->'engaged');
 method_ref:=(v->>'method_id')::uuid; compat:=nullif(v->>'compatibility','')::uuid;
 SELECT * INTO STRICT m FROM tycoon.cultivation_method WHERE id=method_ref AND principal=p AND revision<rev;
 IF compat IS NOT NULL THEN
  proof:=tycoon.private_record(compat,'tycoon.activity_compatibility');
  PERFORM rpg.require(proof.entity_id=p AND rpg.text_array(proof.data->'kinds')@>ARRAY['cultivation'],'actual cultivation compatibility evidence required');
 END IF;
 SELECT coalesce((SELECT (o.receipt->>'tick')::bigint FROM rpg.operations o WHERE o.committed_revision<rev AND o.status='committed' ORDER BY o.committed_revision DESC LIMIT 1),0) INTO prior_tick;
 PERFORM rpg.require((v->>'principal')::uuid=p AND end_value=t AND start_value>=prior_tick AND start_value<=end_value,'invalid authorized cultivation interval');
 b:=tycoon.cultivation_at(rev,start_value);
 r:=(b->>'realm')::integer; s:=(b->>'stage')::integer; g:=(b->>'foundation')::numeric; old_grade:=g;
 w:=(b->>'work_n')::numeric; refine_n:=(b->>'refine_n')::numeric; pure_n:=(b->>'purify_n')::numeric; qi_n:=(b->>'qi_n')::numeric;
 IF r>0 THEN SELECT terms INTO STRICT old_m FROM tycoon.cultivation_method WHERE id=(b->>'method_id')::uuid; END IF;
 cap_mod:=tycoon.effect_total('modifier','qi_capacity','multiply',rev,start_value);
 old_cap:=tycoon.qi_capacity(b,old_m,cap_mod);
 IF k IN ('initiate','practice','refine','recover') THEN
  PERFORM rpg.require(start_value<end_value AND engaged>0 AND engaged<=end_value-start_value,'engaged cultivation time required');
  IF k='initiate' THEN
   PERFORM rpg.keys(d,ARRAY['density','consent'],ARRAY['density','consent']);
   PERFORM rpg.require(r=0 AND d->'consent'='true'::jsonb,'actual voluntary initial refinement required');
   r:=1;s:=1;
  ELSIF k='practice' THEN
   PERFORM rpg.keys(d,ARRAY['density','mode'],ARRAY['density','mode']); mode_value:=d->>'mode';
   PERFORM rpg.require(mode_value IN ('active','passive') AND (mode_value='active' OR tycoon.decimal(m.terms->'passive_fraction')>0),'method does not support this practice');
  ELSE PERFORM rpg.keys(d,ARRAY['density'],ARRAY['density']); END IF;
  PERFORM rpg.require(r>0 AND (k='initiate' OR method_ref::text=b->>'method_id'),'known current method required');
  density:=tycoon.factor(d->'density');
  IF k<>'recover' THEN
   gain:=engaged*density*tycoon.factor(m.terms->'efficiency')*tycoon.foundation_factor(g)*
    (tycoon.attribute_at('COM',rev,start_value)+tycoon.attribute_at('SPI',rev,start_value))*
    tycoon.effect_total('modifier','cultivation_efficiency','multiply',rev,start_value);
   IF mode_value='passive' THEN gain:=gain*tycoon.decimal(m.terms->'passive_fraction'); END IF;
   IF k='refine' THEN refine_n:=refine_n+gain;
   ELSE w:=w+gain; END IF;
   IF r>=2 THEN pure_n:=pure_n+gain*tycoon.decimal(m.terms->'purification'); END IF;
  END IF;
  IF r>=2 THEN
   qi_n:=least(old_cap*480,qi_n+old_cap*engaged*density*tycoon.decimal(m.terms->'recovery'));
  ELSE PERFORM rpg.require(k<>'recover','Qi recovery requires Qi capacity'); END IF;
 ELSE
  PERFORM rpg.require(start_value=end_value AND engaged=0 AND compat IS NULL AND r>0,'zero-time cultivation action required');
  IF k='switch' THEN
   PERFORM rpg.keys(d,ARRAY['consent'],ARRAY['consent']);PERFORM rpg.require(d->'consent'='true'::jsonb,'actual method switch consent required');
  ELSIF k='breakthrough' THEN
   PERFORM rpg.keys(d,ARRAY['consent','insight','stability','scope','preparation_id'],ARRAY['consent','insight','stability','scope','preparation_id']);
   PERFORM rpg.require(d->'consent'='true'::jsonb,'major breakthrough consent required');
   insight:=tycoon.decimal(d->'insight');stability:=tycoon.decimal(d->'stability');scope_value:=tycoon.decimal(d->'scope');
   threshold:=tycoon.stage_work_n(r);
   prep:=nullif(d->>'preparation_id','')::uuid;
   IF prep IS NOT NULL THEN
    SELECT * INTO STRICT prep_row FROM rpg.events WHERE id=prep AND type='tycoon.preparation_fact' AND visibility='private';
    PERFORM rpg.keys(prep_row.data,ARRAY['principal','realm','work_equivalent','basis'],ARRAY['principal','realm','work_equivalent','basis']);
    PERFORM rpg.nonempty(prep_row.data->>'basis');
    PERFORM rpg.require(prep_row.data->>'principal'=p::text AND rpg.uint(prep_row.data->'realm')=r AND prep_row.tick<=t AND prep_row.revision<=rev,'actual scoped preparation required');
    prep_n:=12000*tycoon.decimal(prep_row.data->'work_equivalent');
   END IF;
   PERFORM rpg.require(insight>=1 AND stability>=1 AND scope_value>=1 AND
    (s=10 OR (s-1)*threshold+w+prep_n+CASE WHEN g>=2 THEN threshold ELSE 0 END>=9*threshold),
    'major readiness incomplete; premature-risk adapter not installed');
   IF s=10 THEN g:=g+1; ELSE w:=0; END IF;
   r:=r+1;s:=1;
  ELSIF k='spend' THEN
   PERFORM rpg.keys(d,ARRAY['quantity'],ARRAY['quantity']);
   PERFORM rpg.require(method_ref::text=b->>'method_id' AND r>=2,'actual current Qi method required');
   spend:=tycoon.factor(d->'quantity')*480;
   PERFORM rpg.require(spend<=qi_n,'insufficient current Qi');
   qi_n:=qi_n-spend;
  ELSIF k='assimilate' THEN
   PERFORM rpg.keys(d,ARRAY['activation_id'],ARRAY['activation_id']);
   PERFORM rpg.require(method_ref::text=b->>'method_id','compatible current method required');
   reward:=(d->>'activation_id')::uuid;
   SELECT coalesce(sum(e.value),0)*12000 INTO gain FROM tycoon.reward_effect e
   JOIN tycoon.reward_activation x ON x.id=e.activation_id JOIN tycoon.reward_delivery y ON y.id=x.delivery_id
   WHERE x.id=reward AND x.revision<rev AND x.tick<=t AND y.principal=p AND e.domain='work' AND e.target='cultivation' AND e.operation='add';
   PERFORM rpg.require(gain>0,'actual activated cultivation resource required');
   w:=w+gain;
  ELSE RAISE EXCEPTION 'unsupported cultivation transition' USING ERRCODE='22023'; END IF;
 END IF;
 PERFORM rpg.require(r>=rpg.uint(m.terms->'min_realm') AND (rpg.uint(m.terms->'max_realm')=0 OR r<=rpg.uint(m.terms->'max_realm')),'method outside actual realm scope');
 threshold:=tycoon.stage_work_n(r);
 IF k='refine' THEN
  g:=g+div(refine_n,threshold);refine_n:=mod(refine_n,threshold);
 END IF;
 IF k IN ('initiate','practice','assimilate') THEN
  advance_count:=least(10-s,div(w,threshold))::integer;
  s:=s+advance_count; w:=w-advance_count*threshold;
 END IF;
 a:=jsonb_build_object('realm',r,'stage',s,'foundation',g,'method_id',method_ref,'work_n',w::text,'refine_n',refine_n::text,'purify_n',pure_n::text,'qi_n',qi_n::text);
 cap:=tycoon.qi_capacity(a,m.terms,tycoon.effect_total('modifier','qi_capacity','multiply',rev,t));
 PERFORM rpg.require(qi_n>=0 AND qi_n<=cap*480,'new method capacity would discard Qi; explicit resolution required');
 RETURN jsonb_build_object('before',b,'after',a,'preparation_id',prep,'activation_id',reward,'compatibility_id',compat);
END $$;
CREATE FUNCTION tycoon.cultivate(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; v jsonb; calc jsonb; rev bigint:=(ctx->>'revision')::bigint; t bigint:=rpg.uint(ctx->'tick'); op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.cultivate'); PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.cultivation_fact' AND visibility='private' AND operation_id=op AND tick=t AND revision=rev;
 v:=f.data;
 IF v->>'kind'='breakthrough' THEN PERFORM rpg.require((ctx#>'{authorization,scopes}')?'tycoon.major_breakthrough','reserved major breakthrough authority required'); END IF;
 IF v->>'kind'='risk_breakthrough' THEN PERFORM tycoon.risk_prepare(ctx,f.id,v);END IF;
 calc:=tycoon.cultivation_calculate(v,rev,t);
 INSERT INTO tycoon.cultivation_step VALUES(f.id,op,rev,(v->>'principal')::uuid,v->>'kind',(v->>'method_id')::uuid,
 rpg.uint(v->'from_tick'),t,(calc->>'compatibility_id')::uuid,(calc->>'preparation_id')::uuid,(calc->>'activation_id')::uuid,v,calc->'before',calc->'after');
 PERFORM tycoon.realm_achievement(ctx,f.id);
 RETURN jsonb_build_object('status','recorded','source_id',f.id,'realm',calc#>'{after,realm}','stage',calc#>'{after,stage}');
END $$;
CREATE FUNCTION tycoon.cultivation_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; x tycoon.cultivation_step%ROWTYPE; m tycoon.cultivation_method%ROWTYPE; f rpg.events%ROWTYPE; rr rpg.records%ROWTYPE; calc jsonb; req jsonb; pair record;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR m IN SELECT * FROM tycoon.cultivation_method WHERE operation_id=op LOOP
  IF EXISTS(SELECT 1 FROM tycoon.method_comprehension mc WHERE mc.method_id=m.id AND mc.operation_id=op AND mc.terms=m.terms AND mc.principal=m.principal) THEN
   PERFORM rpg.require(m.revision=rev,'reward method revision mismatch');
  ELSE
   rr:=tycoon.private_record(m.id,'tycoon.cultivation_method');
   PERFORM rpg.require(m.revision=rev AND rr.entity_id=m.principal AND tycoon.method_terms(rr.data)=m.terms,'known method verification mismatch');
  END IF;
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(req->'effects') e JOIN tycoon.cultivation_method cm ON cm.id::text=e#>>'{args,id}' WHERE e->>'action' IN ('record.patch','record.archive')),'registered method terms immutable');
 FOR x IN SELECT * FROM tycoon.cultivation_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.source_id;
  PERFORM rpg.require(f.type='tycoon.cultivation_fact' AND f.visibility='private' AND f.operation_id=op AND f.revision=rev AND f.tick=x.to_tick AND f.data=x.input AND x.revision=rev AND x.principal::text=x.input->>'principal' AND x.kind=x.input->>'kind' AND x.method_id::text=x.input->>'method_id' AND x.from_tick=rpg.uint(x.input->'from_tick'),'cultivation actual fact mismatch');
  IF x.kind='breakthrough' THEN PERFORM rpg.require(req#>'{authorization,scopes}'?'tycoon.major_breakthrough','major authorization mismatch'); END IF;
  calc:=tycoon.cultivation_calculate(x.input,rev,x.to_tick);
  PERFORM rpg.require(x.before_state=calc->'before' AND x.after_state=calc->'after' AND x.compatibility_id IS NOT DISTINCT FROM (calc->>'compatibility_id')::uuid AND x.preparation_id IS NOT DISTINCT FROM (calc->>'preparation_id')::uuid AND x.reward_activation_id IS NOT DISTINCT FROM (calc->>'activation_id')::uuid,'cultivation transition mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.cultivation_step WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.cultivate'),'cultivation action coverage mismatch');
 FOR pair IN SELECT c.compatibility_id AS cid,a.compatibility_id AS aid,a.kind,c.principal FROM tycoon.cultivation_step c JOIN tycoon.activity a ON c.from_tick<c.to_tick AND c.from_tick<a.to_tick AND a.from_tick<c.to_tick WHERE c.operation_id=op OR a.operation_id=op LOOP
  PERFORM rpg.require(pair.cid IS NOT NULL AND pair.cid=pair.aid,'overlapping cultivation without compatible authority');
  rr:=tycoon.private_record(pair.cid,'tycoon.activity_compatibility');
  PERFORM rpg.require(rr.entity_id=pair.principal AND rpg.text_array(rr.data->'kinds')@>ARRAY['cultivation',pair.kind],'actual simultaneous cultivation capability required');
 END LOOP;
 RETURN jsonb_build_object('status','ok','methods',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(cm) ORDER BY cm.id),'[]') FROM tycoon.cultivation_method cm WHERE cm.operation_id=op)),'steps',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(cs) ORDER BY cs.source_id),'[]') FROM tycoon.cultivation_step cs WHERE cs.operation_id=op)));
END $$;
-- Existing base and independent reward modifiers retained, with current realm factor applied once.
CREATE OR REPLACE FUNCTION tycoon.attribute_at(attr text,rev bigint,through_tick bigint) RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE b numeric; w numeric; c jsonb;
BEGIN
 IF attr='LUCK' THEN RETURN tycoon.luck(through_tick); END IF;
 PERFORM rpg.require(attr=ANY(ARRAY['STR','AGI','CON','INT','COM','PER','SPI','CHA']),'unknown attribute');
 SELECT tycoon.decimal(attributes->attr) INTO STRICT b FROM tycoon.progress_origin;
 w:=tycoon.work_fixed('training',tycoon.prior_numerator('training',attr,rev,through_tick));
 c:=tycoon.cultivation_at(rev,through_tick);
 RETURN (b+tycoon.isqrt(div(w*1000000000000::numeric,10))/1000000000000::numeric+tycoon.effect_total('base',attr,'add',rev,through_tick)+tycoon.resonance_bonus(attr,rev,through_tick))*tycoon.effect_total('modifier',attr,'multiply',rev,through_tick)*tycoon.cultivation_factor((c->>'realm')::integer,(c->>'stage')::integer,attr);
END $$;
CREATE OR REPLACE FUNCTION tycoon.verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f jsonb;s jsonb;p jsonb;x jsonb;y jsonb;z jsonb;m jsonb;a jsonb;w jsonb;e jsonb;h jsonb;k jsonb;v jsonb;ev jsonb;gn jsonb;cp jsonb;iv jsonb;mc jsonb;fr jsonb;hc jsonb;cf jsonb;rk jsonb;es jsonb;su jsonb;di jsonb;ba jsonb;
BEGIN
 f:=tycoon.finance_verify(ctx,args); s:=tycoon.system_verify(ctx,args); p:=tycoon.period_verify(ctx,args); x:=tycoon.progress_verify(ctx,args); y:=tycoon.reward_verify(ctx,args); z:=tycoon.cultivation_verify(ctx,args); m:=tycoon.mission_verify(ctx,args); a:=tycoon.milestone_verify(ctx,args); w:=tycoon.world_verify(ctx,args); e:=tycoon.economic_verify(ctx,args); h:=tycoon.title_verify(ctx,args); k:=tycoon.equity_verify(ctx,args); v:=tycoon.portfolio_verify(ctx,args); ev:=tycoon.event_verify(ctx,args); gn:=tycoon.genesis_verify(ctx,args); cp:=tycoon.capability_verify(ctx,args); iv:=tycoon.inventory_verify(ctx,args); mc:=tycoon.comprehension_verify(ctx,args); fr:=tycoon.frontier_verify(ctx,args); hc:=tycoon.condition_verify(ctx,args); cf:=tycoon.conflict_verify(ctx,args); rk:=tycoon.risk_verify(ctx,args); es:=tycoon.segment_close_verify(ctx,args); su:=tycoon.subsidiary_verify(ctx,args); di:=tycoon.distribution_verify(ctx,args); ba:=tycoon.barter_verify(ctx,args);
 PERFORM rpg.require(f->>'status'='ok' AND s->>'status'='ok' AND p->>'status'='ok' AND x->>'status'='ok' AND y->>'status'='ok' AND z->>'status'='ok' AND m->>'status'='ok' AND a->>'status'='ok' AND w->>'status'='ok' AND e->>'status'='ok' AND h->>'status'='ok' AND k->>'status'='ok' AND v->>'status'='ok' AND ev->>'status'='ok' AND gn->>'status'='ok' AND cp->>'status'='ok' AND iv->>'status'='ok' AND mc->>'status'='ok' AND fr->>'status'='ok' AND hc->>'status'='ok' AND cf->>'status'='ok' AND rk->>'status'='ok' AND es->>'status'='ok' AND su->>'status'='ok' AND di->>'status'='ok' AND ba->>'status'='ok','candidate module verification');
 RETURN jsonb_build_object('status','ok','finance',f,'system',s,'period',p,'progress',x,'reward',y,'cultivation',z,'mission',m,'milestones',a,'world',w,'economic',e,'title',h,'equity',k,'portfolio',v,'events',ev,'genesis',gn,'capabilities',cp,'inventory',iv,'comprehension',mc,'frontier',fr,'condition',hc,'conflict',cf,'risk',rk,'early_settlement',es,'subsidiaries',su,'distributions',di,'barter',ba);
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['cultivation_method','cultivation_step'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES ('tycoon.register_method','tycoon','tycoon.register_method(jsonb,jsonb)'),('tycoon.cultivate','tycoon','tycoon.cultivate(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
