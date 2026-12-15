-- V2 immutable generated content, not a catalog of possible items.
CREATE TABLE tycoon.generated_spec(
 credit_id uuid PRIMARY KEY REFERENCES tycoon.generator_grant(credit_id),entry_id text UNIQUE NOT NULL,
 operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 specification jsonb NOT NULL,entry_doc jsonb NOT NULL,adapter jsonb NOT NULL
);
CREATE TABLE tycoon.generated_currency(delivery_id uuid PRIMARY KEY REFERENCES tycoon.reward_delivery(id),transfer_id uuid UNIQUE NOT NULL REFERENCES rpg_ledger.transfers(id),operation_id uuid NOT NULL REFERENCES rpg.operations(id));
CREATE FUNCTION tycoon.generated_terms(g tycoon.reward_grant,s jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE x tycoon.generator_grant%ROWTYPE;c text;theme text;a text;family text;portions integer;effects jsonb;e jsonb;n numeric;ri integer;ad jsonb;k text;domain text;target text;operation text;
BEGIN
 SELECT * INTO STRICT x FROM tycoon.generator_grant WHERE credit_id=g.credit_id;
 c:=x.terms->>'category';theme:=x.terms->>'theme';ri:=(x.terms->>'rarity_index')::integer;
 PERFORM rpg.require(c<>'attribute','automatic attribute grant cannot be generated');
 PERFORM rpg.keys(s,ARRAY['name','effect','scope','limits','duration','adapter','portions','mechanical_effects','minimum_rank','method_terms','remedy','denomination','amount','activation'],ARRAY['name','effect','scope','limits','duration','adapter','portions','mechanical_effects']);
 FOREACH k IN ARRAY ARRAY['name','effect','scope','limits','duration'] LOOP PERFORM rpg.nonempty(s->>k);END LOOP;
 a:=s->>'adapter';
 PERFORM rpg.require(CASE WHEN a IN('mastery_entitlement','method_entitlement') THEN s->>'activation' IN('direct_comprehension','voluntary') WHEN a IN('consumable_delivery','permanent_enhancement') THEN s->>'activation'='voluntary' ELSE s->>'activation'='delivery' END,'invalid generated activation policy');
 PERFORM rpg.require(coalesce(('{"skill_mastery":["mastery_entitlement"],"knowledge":["blueprint_entitlement"],"technology":["blueprint_entitlement"],"enterprise":["title_delivery"],"property":["title_delivery"],"equipment":["item_delivery","title_delivery"],"transport":["title_delivery"],"materials":["item_delivery","consumable_delivery"],"medicine":["consumable_delivery"],"currency":["currency_delivery"],"access":["access_entitlement"],"professional_services":["independent_service_or_introduction"],"infrastructure":["title_delivery","blueprint_entitlement"],"trade_rights":["access_entitlement"],"cultivation_method":["method_entitlement"],"martial_technique":["mastery_entitlement","blueprint_entitlement"],"spiritual_knowledge":["blueprint_entitlement"],"cultivation_physique":["permanent_enhancement"],"spiritual_artifact":["item_delivery"],"cultivation_resource":["consumable_delivery","item_delivery"],"spiritual_medicine":["consumable_delivery"],"formation":["blueprint_entitlement","item_delivery"],"martial_inheritance":["access_entitlement","method_entitlement","mastery_entitlement"],"cultivation_domain":["title_delivery","access_entitlement"],"spiritual_currency":["currency_delivery"],"martial_service":["independent_service_or_introduction"],"spiritual_companion":["independent_service_or_introduction","nonliving_agent_delivery"],"intrinsic_ability":["permanent_enhancement"],"general_talent":["permanent_enhancement"],"inherent_resilience":["permanent_enhancement"]}'::jsonb->c)?a,false),'adapter outside committed category');
 portions:=rpg.uint(s->'portions')::integer;
 PERFORM rpg.require(portions>0 AND (portions=1 OR a='consumable_delivery'),'invalid generated quantity');
 effects:=s->'mechanical_effects';
 PERFORM rpg.require(jsonb_typeof(effects)='array' AND (jsonb_array_length(effects)=0 OR a IN('permanent_enhancement','consumable_delivery')),'invalid generated effects route');
 FOR e IN SELECT value FROM jsonb_array_elements(effects) LOOP
  PERFORM rpg.keys(e,ARRAY['domain','target','operation','value'],ARRAY['domain','target','operation','value']);
  domain:=e->>'domain';target:=e->>'target';operation:=e->>'operation';
  PERFORM rpg.require(jsonb_typeof(e->'value')='string' AND e->>'value'~'^[1-9][0-9]*$','invalid exact numeric reward');
  n:=tycoon.decimal(e->'value');
  PERFORM rpg.require((theme='cultivation' AND ((domain='work' AND target='cultivation' AND operation='add' AND a='consumable_delivery' AND n<=power(10::numeric,3*(ri+1))) OR (domain='base' AND target='qi_purity' AND operation='add' AND n<=power(10::numeric,ri+1)) OR (domain='modifier' AND target IN('qi_purity','qi_capacity','cultivation_efficiency') AND operation='multiply' AND n<=power(10::numeric,ri+1)))) OR (theme='personal_enhancement' AND domain='affinity' AND target='learning' AND operation='multiply' AND n<=power(10::numeric,ri+1)),'unsupported or out-of-grade numeric effect');
 END LOOP;
 PERFORM rpg.require((a='mastery_entitlement')=(s?'minimum_rank') AND (a='method_entitlement')=(s?'method_terms') AND (a='currency_delivery')=(s?'denomination' AND s?'amount'),'missing or incompatible adapter parameters');
 IF a='mastery_entitlement' THEN PERFORM rpg.require(rpg.uint(s->'minimum_rank')=least(9,ri+4),'mastery rank outside generated rarity'); END IF;
 IF a='method_entitlement' THEN
  PERFORM tycoon.method_terms(s->'method_terms');
  PERFORM rpg.require(tycoon.decimal(s#>'{method_terms,efficiency}')<=power(10::numeric,ri+1) AND tycoon.decimal(s#>'{method_terms,capacity}')<=power(10::numeric,ri+1) AND tycoon.decimal(s#>'{method_terms,purification}')<=power(10::numeric,ri+1),'method terms exceed grade');
 END IF;
 IF s?'remedy' THEN PERFORM rpg.require(a='consumable_delivery' AND s->>'remedy' IN('ordinary','higher_order') AND c IN('medicine','spiritual_medicine') AND (s->>'remedy'='ordinary' OR ri>=2),'incompatible remedy');END IF;
 IF a='currency_delivery' THEN
  PERFORM rpg.require((SELECT config#>'{modules,ledger,config,denominations}' FROM rpg.installation)?(s->>'denomination') AND (CASE WHEN theme='cultivation' THEN s->>'denomination' IN('SH','IE') ELSE s->>'denomination' IN('CR','VM','SD','OU') END) AND tycoon.decimal(s->'amount')>0,'invalid denomination or amount');
 ELSE PERFORM rpg.require(NOT(s?'denomination') AND NOT(s?'amount'),'unexpected currency parameters');END IF;
 family:=CASE WHEN a='consumable_delivery' THEN 'material' WHEN a='method_entitlement' THEN 'cultivation' WHEN a='mastery_entitlement' THEN 'mastery' WHEN a='title_delivery' THEN 'asset' WHEN a='permanent_enhancement' THEN 'innate' ELSE c END;
 ad:=jsonb_build_object('id',g.entry_id,'adapter',a,'source_effect_id',g.entry_id,'quantity',1,'mechanical_effects',effects,'mechanical_effects_per_unit',true,'portions',portions,'activation',s->>'activation');
 FOREACH k IN ARRAY ARRAY['minimum_rank','method_terms','remedy','denomination','amount'] LOOP IF s?k THEN ad:=ad||jsonb_build_object(k,s->k);END IF;END LOOP;
 RETURN jsonb_build_object('entry',jsonb_build_object('id',g.entry_id,'name',s->>'name','tier',x.terms->>'rarity','theme',theme,'category',c,'family',family,'effect',s->>'effect','scope',s->>'scope','limits',s->>'limits','duration',s->>'duration','quantity',1,'repeat','stackable independent instance','activation',s->>'activation'),'adapter',ad);
END $$;
CREATE FUNCTION tycoon.register_generated(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE g tycoon.reward_grant%ROWTYPE;v jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.register_generated');PERFORM rpg.keys(d,ARRAY['credit_id','specification'],ARRAY['credit_id','specification']);
 SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=(d->>'credit_id')::uuid;
 PERFORM rpg.require((SELECT revision FROM tycoon.generator_grant WHERE credit_id=g.credit_id)<rev AND g.tick<=t,'committed classification required before content generation');
 v:=tycoon.generated_terms(g,d->'specification');
 INSERT INTO tycoon.generated_spec VALUES(g.credit_id,g.entry_id,op,rev,t,d->'specification',v->'entry',v->'adapter');
 RETURN jsonb_build_object('credit_id',g.credit_id,'entry_id',g.entry_id,'specification_digest',rpg.digest(d->'specification'),'status','registered');
END $$;
CREATE OR REPLACE FUNCTION tycoon.adapter_for(entry text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT s.adapter FROM tycoon.generated_spec s WHERE s.entry_id=entry),(SELECT e FROM tycoon.adapter_catalog a CROSS JOIN LATERAL jsonb_array_elements(a.doc->'entries') e WHERE e->>'id'=entry))
$$;
CREATE OR REPLACE FUNCTION tycoon.catalog_entry(entry text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT s.entry_doc FROM tycoon.generated_spec s WHERE s.entry_id=entry),(SELECT e FROM tycoon.catalog a CROSS JOIN LATERAL jsonb_array_elements(a.doc->'entries') e WHERE e->>'id'=entry))
$$;
CREATE FUNCTION tycoon.delivery_adapter_digest(entry text) RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT rpg.digest(jsonb_build_object('specification',s.specification,'adapter',s.adapter,'entry',s.entry_doc)) FROM tycoon.generated_spec s WHERE s.entry_id=entry),(SELECT rpg.digest(doc) FROM tycoon.adapter_catalog))
$$;
CREATE FUNCTION tycoon.generated_currency_reward(ctx jsonb,delivery_ref uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE;a jsonb;tr tycoon.treasury%ROWTYPE;tid uuid;
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery_ref;
 a:=tycoon.adapter_for(d.entry_id);IF a->>'adapter'<>'currency_delivery' THEN RETURN;END IF;
 SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=a->>'denomination';
 tid:=tycoon.transfer(ctx,d.id,'generated-currency',tr.issuer,tr.beneficiary,tycoon.decimal(a->'amount'));
 INSERT INTO tycoon.generated_currency VALUES(d.id,tid,d.operation_id);
END $$;
CREATE FUNCTION tycoon.generated_currency_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.generated_currency x WHERE x.operation_id=op AND x.transfer_id=tid)
$$;
CREATE FUNCTION tycoon.generated_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;s tycoon.generated_spec%ROWTYPE;g tycoon.reward_grant%ROWTYPE;x tycoon.generated_currency%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;tr rpg_ledger.transfers%ROWTYPE;treas tycoon.treasury%ROWTYPE;v jsonb;a jsonb;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR s IN SELECT * FROM tycoon.generated_spec WHERE operation_id=op LOOP
  SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=s.credit_id;v:=tycoon.generated_terms(g,s.specification);
  PERFORM rpg.require(s.entry_id=g.entry_id AND s.revision=rev AND (SELECT revision FROM tycoon.generator_grant WHERE credit_id=g.credit_id)<rev AND s.tick>=g.tick AND s.entry_doc=v->'entry' AND s.adapter=v->'adapter' AND (SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.register_generated' AND e#>>'{args,credit_id}'=s.credit_id::text AND e#>'{args,specification}'=s.specification AND rpg.uint(e->'tick')=s.tick)=1,'generated specification mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.generated_spec WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.register_generated'),'specification action coverage');
 FOR x IN SELECT * FROM tycoon.generated_currency WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=x.delivery_id AND operation_id=op;
  a:=tycoon.adapter_for(d.entry_id);SELECT * INTO STRICT treas FROM tycoon.treasury WHERE currency=a->>'denomination';SELECT * INTO STRICT tr FROM rpg_ledger.transfers WHERE id=x.transfer_id;
  PERFORM rpg.require(a->>'adapter'='currency_delivery' AND tr.id=tycoon.id_for(d.id,'generated-currency') AND tr.operation_id=op AND tr.revision=rev AND tr.tick=d.tick AND tr.debit=treas.issuer AND tr.credit=treas.beneficiary AND tr.denomination=a->>'denomination' AND tr.amount=tycoon.decimal(a->'amount'),'generated currency mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery d2 WHERE d2.operation_id=op AND tycoon.adapter_for(d2.entry_id)->>'adapter'='currency_delivery' AND NOT EXISTS(SELECT 1 FROM tycoon.generated_currency x2 WHERE x2.delivery_id=d2.id AND x2.operation_id=op)),'missing currency settlement');
 RETURN jsonb_build_object('specifications',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.credit_id),'[]') FROM tycoon.generated_spec z WHERE operation_id=op)),'currency',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.delivery_id),'[]') FROM tycoon.generated_currency z WHERE operation_id=op)));
END $$;
CREATE OR REPLACE FUNCTION tycoon.portion_count(entry text) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT (adapter->>'portions')::integer FROM tycoon.generated_spec WHERE entry_id=entry),CASE entry WHEN 'R5-1-A' THEN 3 WHEN 'R5-2-A' THEN 5 WHEN 'R5-3-A' THEN 3 ELSE 1 END)
$$;
CREATE OR REPLACE FUNCTION tycoon.material_quantitative(entry text) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT entry IN('R5-2-A','R5-2-B','R5-3-A','R5-3-B','R5-4-A','R5-4-B','R5-7-A','R5-7-B') OR EXISTS(SELECT 1 FROM tycoon.generated_spec WHERE entry_id=entry AND adapter->>'adapter'='consumable_delivery' AND jsonb_array_length(adapter->'mechanical_effects')>0)
$$;
CREATE OR REPLACE FUNCTION tycoon.qualitative_material(entry text) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT entry IN('R5-5-A','R5-5-B','R5-6-A','R5-6-B','R5-8-A','R5-8-B','R5-9-A','R5-9-B') OR EXISTS(SELECT 1 FROM tycoon.generated_spec WHERE entry_id=entry AND adapter->>'adapter' IN('permanent_enhancement','consumable_delivery') AND NOT(adapter?'remedy'))
$$;
CREATE FUNCTION tycoon.remedy_kind(entry text) RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT adapter->>'remedy' FROM tycoon.generated_spec WHERE entry_id=entry),CASE WHEN entry IN('R5-1-A','R5-1-B') THEN 'ordinary' WHEN entry IN('R5-5-A','R5-5-B') THEN 'higher_order' END)
$$;


CREATE FUNCTION tycoon.direct_reward(entry text) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT adapter->>'activation'='direct_comprehension' FROM tycoon.generated_spec WHERE entry_id=entry),right(entry,2)='-A')
$$;
CREATE OR REPLACE FUNCTION tycoon.reward_method_terms(entry text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE m jsonb:=tycoon.adapter_for(entry)->'method';n integer;lo integer;hi integer;
BEGIN
 PERFORM rpg.require(tycoon.adapter_for(entry)->>'adapter'='method_entitlement','actual method reward required');
 IF tycoon.adapter_for(entry)?'method_terms' THEN RETURN tycoon.method_terms(tycoon.adapter_for(entry)->'method_terms'); END IF;
 n:=split_part(entry,'-',2)::integer;
 -- Higher-order qualitative methods retain their exact catalog scope; ordinary numerical work uses baseline terms, not invented multipliers.
 IF m IS NULL THEN RETURN tycoon.method_terms('{"efficiency":"1","capacity":"1","recovery":"1","purification":"1","passive_fraction":"0","min_realm":"1","max_realm":"0","basis":"system qualitative method; actual compatible scope governed by catalog"}'::jsonb);END IF;
 lo:=CASE n WHEN 2 THEN 2 WHEN 3 THEN 3 ELSE 1 END;
 hi:=CASE n WHEN 1 THEN 1 WHEN 2 THEN 2 WHEN 3 THEN 4 WHEN 4 THEN 10 WHEN 5 THEN 13 END;
 PERFORM rpg.require(hi IS NOT NULL,'unknown numerical method scope');
 -- Unspecified quantitative terms use ordinary baseline; passive practice conservative quarter rate.
 RETURN tycoon.method_terms(jsonb_build_object('efficiency',coalesce(m->>'efficiency','1'),'capacity',coalesce(m->>'capacity','1'),'recovery','1','purification',coalesce(m->>'purification','1'),'passive_fraction',CASE WHEN m->'passive'='true'::jsonb THEN '0.25' ELSE '0' END,'min_realm',lo::text,'max_realm',hi::text,'basis','system.reward:'||entry));
END $$;

CREATE OR REPLACE FUNCTION tycoon.deliver(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE; g tycoon.reward_grant%ROWTYPE; r rpg.records%ROWTYPE; v jsonb; a jsonb; ordinal_value integer; delivery_ref uuid; skill_ref uuid; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; tick_value bigint:=rpg.uint(ctx->'tick'); ad text;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.deliver'); PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.delivery_fact' AND visibility='private'; v:=f.data;
 PERFORM rpg.keys(v,ARRAY['credit_id','ordinal','entry_id','actual_record','skill_id','basis'],ARRAY['credit_id','ordinal','entry_id','actual_record','skill_id','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=(v->>'credit_id')::uuid;
 SELECT * INTO STRICT r FROM rpg.records WHERE rpg.records.id=(v->>'actual_record')::uuid AND NOT archived;
 ordinal_value:=rpg.uint(v->'ordinal')::integer; skill_ref:=nullif(v->>'skill_id','')::uuid;
 a:=tycoon.adapter_for(g.entry_id); ad:=tycoon.delivery_adapter_digest(g.entry_id);
 PERFORM rpg.require(a IS NOT NULL AND EXISTS(SELECT 1 FROM tycoon.generated_spec s WHERE s.credit_id=g.credit_id AND s.entry_id=g.entry_id AND s.revision<=rev),'actual immutable generated specification required');
 PERFORM rpg.require(f.tick=tick_value AND f.revision<=rev AND g.tick<=tick_value AND ordinal_value BETWEEN 1 AND g.quantity AND g.entry_id=v->>'entry_id' AND r.entity_id=g.principal AND f.operation_id=op AND f.revision=rev,'invalid actual delivery evidence');
 IF a->>'adapter'='title_delivery' THEN
  PERFORM rpg.require(r.revision=rev AND r.type='tycoon.asset_title' AND r.data->>'description'=tycoon.catalog_entry(g.entry_id)->>'effect' AND tycoon.decimal(r.data->'ownership_fraction')=1 AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=(r.data->>'asset_id')::uuid AND e.type=CASE WHEN tycoon.catalog_entry(g.entry_id)->>'category'='enterprise' THEN 'tycoon.organization' ELSE 'tycoon.asset' END AND NOT archived),'actual full ownership title required');
 ELSE
  PERFORM rpg.require(r.type='tycoon.reward_instance' AND r.visibility='private' AND r.data->>'credit_id'=g.credit_id::text AND rpg.uint(r.data->'ordinal')=ordinal_value AND r.data->>'entry_id'=g.entry_id AND r.data->>'adapter'=a->>'adapter','actual reward instance identity mismatch');
  PERFORM rpg.nonempty(r.data->>'basis'); PERFORM rpg.require(r.revision=rev AND r.data->>'description'=tycoon.catalog_entry(g.entry_id)->>'effect','delivered description must match immutable generated effect');
 END IF;
 IF a->>'adapter'='mastery_entitlement' AND tycoon.direct_reward(g.entry_id) THEN
  PERFORM rpg.require(skill_ref IS NOT NULL,'direct mastery requires actual skill scope');
 ELSE PERFORM rpg.require(skill_ref IS NULL,'unexpected delivery mastery scope'); END IF;
 delivery_ref:=tycoon.id_for(g.credit_id,'delivery:'||ordinal_value);
 INSERT INTO tycoon.reward_delivery VALUES(delivery_ref,g.credit_id,ordinal_value,g.principal,g.entry_id,ad,f.id,r.id,to_jsonb(r),op,rev,tick_value);
 PERFORM tycoon.title_reward(ctx,delivery_ref);
 PERFORM tycoon.equity_reward(ctx,delivery_ref);
 PERFORM tycoon.comprehend_reward(ctx,delivery_ref);
 PERFORM tycoon.material_receive(ctx,delivery_ref);
 PERFORM tycoon.generated_currency_reward(ctx,delivery_ref);
 IF skill_ref IS NOT NULL THEN PERFORM tycoon.apply_adapter(ctx,delivery_ref,f.id,'direct_mastery',skill_ref); END IF;
 RETURN jsonb_build_object('delivery_id',delivery_ref,'credit_id',g.credit_id,'ordinal',ordinal_value,'status','delivered');
END $$;

CREATE OR REPLACE FUNCTION tycoon.reward_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; d tycoon.reward_delivery%ROWTYPE; a tycoon.reward_activation%ROWTYPE; g tycoon.reward_grant%ROWTYPE; f rpg.events%ROWTYPE; m jsonb; expected jsonb; actual jsonb; ad text;
BEGIN

 FOR d IN SELECT * FROM tycoon.reward_delivery WHERE operation_id=op LOOP
  SELECT * INTO STRICT g FROM tycoon.reward_grant WHERE credit_id=d.credit_id;
  ad:=tycoon.delivery_adapter_digest(d.entry_id);
  SELECT * INTO STRICT f FROM rpg.events WHERE id=d.fact_id;
  PERFORM rpg.require(d.id=tycoon.id_for(d.credit_id,'delivery:'||d.ordinal) AND d.principal=g.principal AND d.entry_id=g.entry_id AND d.ordinal BETWEEN 1 AND g.quantity AND d.adapter_digest=ad AND f.type='tycoon.delivery_fact' AND f.visibility='private' AND f.tick=d.tick AND f.data->>'credit_id'=d.credit_id::text AND rpg.uint(f.data->'ordinal')=d.ordinal AND f.data->>'entry_id'=d.entry_id AND f.data->>'actual_record'=d.actual_record::text AND d.actual_snapshot->>'id'=d.actual_record::text AND d.actual_snapshot->>'entity_id'=d.principal::text,'delivery verification mismatch');
  m:=tycoon.adapter_for(d.entry_id);
  IF m->>'adapter'='title_delivery' THEN
   PERFORM rpg.require(d.actual_snapshot->>'type'='tycoon.asset_title' AND d.actual_snapshot#>>'{data,description}'=tycoon.catalog_entry(d.entry_id)->>'effect' AND tycoon.decimal(d.actual_snapshot#>'{data,ownership_fraction}')=1,'delivered title mismatch');
  ELSE
   PERFORM rpg.require(d.actual_snapshot->>'type'='tycoon.reward_instance' AND d.actual_snapshot#>>'{data,credit_id}'=d.credit_id::text AND rpg.uint(d.actual_snapshot#>'{data,ordinal}')=d.ordinal AND d.actual_snapshot#>>'{data,entry_id}'=d.entry_id AND d.actual_snapshot#>>'{data,adapter}'=m->>'adapter' AND d.actual_snapshot#>>'{data,description}'=tycoon.catalog_entry(d.entry_id)->>'effect','delivered instance mismatch');
  END IF;
  IF m->>'adapter'='mastery_entitlement' AND tycoon.direct_reward(d.entry_id) THEN
   PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.reward_activation x WHERE x.delivery_id=d.id AND x.mode='direct_mastery' AND x.operation_id=op),'missing direct mastery');
  END IF;
 END LOOP;
 FOR a IN SELECT * FROM tycoon.reward_activation WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=a.delivery_id;
  SELECT * INTO STRICT f FROM rpg.events WHERE id=a.fact_id;
  m:=tycoon.adapter_for(a.entry_id); ad:=tycoon.delivery_adapter_digest(a.entry_id);
  PERFORM rpg.require(a.id=tycoon.id_for(d.id,CASE WHEN a.portion=1 THEN 'activation' ELSE 'activation:'||a.portion END) AND a.portion=(SELECT count(*) FROM tycoon.reward_activation prior WHERE prior.delivery_id=d.id AND prior.revision<=a.revision) AND a.portion<=coalesce((SELECT portions FROM tycoon.material_stock WHERE delivery_id=d.id),1) AND a.entry_id=d.entry_id AND a.adapter_digest=ad AND d.tick<=a.tick AND f.tick=a.tick,'activation identity mismatch');
  IF a.mode='direct_mastery' THEN
   PERFORM rpg.require(m->>'adapter'='mastery_entitlement' AND tycoon.direct_reward(d.entry_id) AND f.id=d.fact_id AND f.type='tycoon.delivery_fact' AND f.data->>'skill_id'=a.skill_id::text,'direct mastery evidence mismatch');
  ELSE
   PERFORM rpg.require(f.type='tycoon.activation_fact' AND f.visibility='private' AND f.data->'consent'='true'::jsonb AND f.data->>'delivery_id'=d.id::text AND f.data->>'entry_id'=d.entry_id AND nullif(f.data->>'skill_id','')::uuid IS NOT DISTINCT FROM a.skill_id,'activation consent mismatch');
  END IF;
  PERFORM tycoon.reward_outcome(d,f);
  expected:=m->'mechanical_effects';
  SELECT coalesce(jsonb_agg(jsonb_build_object('domain',e.domain,'target',e.target,'operation',e.operation,'value',e.value::text) ORDER BY e.ordinal),'[]') INTO actual FROM tycoon.reward_effect e WHERE e.activation_id=a.id;
  PERFORM rpg.require(expected=actual AND ((m?'minimum_rank') AND tycoon.reward_recipient(d,f.data)=d.principal)=EXISTS(SELECT 1 FROM tycoon.mastery_award x WHERE x.activation_id=a.id),'exact reward effect or mastery mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations o CROSS JOIN LATERAL jsonb_array_elements(o.request->'effects') e JOIN rpg.events outcome_event ON outcome_event.type='tycoon.activation_fact' AND outcome_event.data->>'outcome_id'=e#>>'{args,id}' JOIN tycoon.reward_activation ra ON ra.fact_id=outcome_event.id WHERE o.id=op AND e->>'action' IN ('record.patch','record.archive')),'durable reward outcome records immutable');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations o CROSS JOIN LATERAL jsonb_array_elements(o.request->'effects') e JOIN tycoon.reward_delivery rd ON rd.actual_record::text=e#>>'{args,id}' WHERE o.id=op AND e->>'action' IN('record.patch','record.archive') AND rd.actual_snapshot->>'type'='tycoon.reward_instance'),'delivered instance records immutable');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.reward_activation WHERE operation_id=op)<=1 AND NOT(EXISTS(SELECT 1 FROM tycoon.activity WHERE operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.reward_activation WHERE operation_id=op)),'dedicated reward activation/progression operations');
 RETURN tycoon.generated_verify(ctx,args)||jsonb_build_object('status','ok','delivery',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.reward_delivery x WHERE operation_id=op)),'activation',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.reward_activation x WHERE operation_id=op)),'effects',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.activation_id,x.ordinal),'[]') FROM tycoon.reward_effect x JOIN tycoon.reward_activation y ON y.id=x.activation_id WHERE y.operation_id=op)),'mastery',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.activation_id),'[]') FROM tycoon.mastery_award x JOIN tycoon.reward_activation y ON y.id=x.activation_id WHERE y.operation_id=op)));
END $$;

CREATE OR REPLACE FUNCTION tycoon.finance_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; f tycoon.finance%ROWTYPE; o tycoon.finance%ROWTYPE; tr tycoon.treasury%ROWTYPE; ext rpg_ledger.transfers%ROWTYPE; sys rpg_ledger.transfers%ROWTYPE; before_debt numeric; reversed numeric; expected boolean; basis jsonb; fact rpg.events%ROWTYPE;
BEGIN
 FOR f IN SELECT * FROM tycoon.finance WHERE operation_id=op ORDER BY seq LOOP
  SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=f.currency;
  SELECT * INTO STRICT ext FROM rpg_ledger.transfers WHERE id=f.external_id;
  PERFORM rpg.require(ext.id=tycoon.id_for(f.id,'external') AND ext.operation_id=op AND ext.revision=f.revision AND ext.debit=f.debit AND ext.credit=f.credit AND ext.denomination=f.currency AND ext.amount=f.amount AND f.gross_rebate=f.amount*f.rate,'financial transfer mismatch');
  before_debt:=tycoon.debt_before(f.currency,f.revision,f.seq);
  PERFORM rpg.require(before_debt=f.debt_before AND f.authority_snapshot->>'principal'=f.principal::text AND f.authority_snapshot->>'actor'=f.actor::text,'financial debt or authority snapshot mismatch');
  basis:=f.evidence#>'{record,data}';
  SELECT * INTO STRICT fact FROM rpg.events WHERE id=f.source_id;
  PERFORM rpg.require(fact.type='tycoon.commercial_fact' AND fact.visibility='private' AND fact.tick<=ext.tick AND fact.revision<=f.revision AND fact.data->>'kind'=f.kind AND (fact.data->>'debit')::uuid=f.debit AND (fact.data->>'credit')::uuid=f.credit AND tycoon.decimal(fact.data->'amount')=f.amount AND fact.data->>'classification'=CASE WHEN f.kind='payment' THEN basis->>'classification' ELSE 'refund' END AND basis->>'actual_basis'=f.source_id::text,'commercial fact mismatch');
  PERFORM rpg.require(tycoon.decimal(basis->'amount')=f.amount AND basis->>'actor'=f.actor::text,'frozen evidence mismatch');
  IF f.kind='payment' THEN
   PERFORM rpg.require(f.evidence->>'payer_owner'=(SELECT owner_id::text FROM rpg_ledger.accounts WHERE id=f.debit) AND f.evidence->>'recipient_owner'=(SELECT owner_id::text FROM rpg_ledger.accounts WHERE id=f.credit) AND (f.evidence->>'payer_controlled')::boolean=tycoon.control_at((f.evidence->>'payer_owner')::uuid,f.principal,f.revision) AND (f.evidence->'payer_controlled'='true'::jsonb OR (EXISTS(SELECT 1 FROM tycoon.operating_payment z JOIN tycoon.operating_segment sg ON sg.id=z.segment_id WHERE z.payment_id=f.id AND NOT sg.rebate_eligible) AND f.authority_snapshot=tycoon.independent_management(f.principal,f.actor,f.debit,f.mandate_id,f.revision,'tycoon.payment'))) AND (f.evidence->>'recipient_controlled')::boolean=tycoon.control_at((f.evidence->>'recipient_owner')::uuid,f.principal,f.revision),'historical control evidence mismatch');
   expected:=f.evidence->'payer_controlled'='true'::jsonb AND basis->>'classification'='external' AND f.evidence->'recipient_controlled'='false'::jsonb AND f.evidence->>'payer_owner'<>f.evidence->>'recipient_owner';
   PERFORM rpg.require(f.eligible=expected AND f.rate=CASE WHEN expected THEN 2 ELSE 0 END AND f.net_system=greatest(0,f.gross_rebate-f.debt_before) AND f.debt_after=greatest(0,f.debt_before-f.gross_rebate),'payment calculation mismatch');
  ELSE
   SELECT * INTO STRICT o FROM tycoon.finance WHERE id=f.original_id AND kind='payment';
   SELECT coalesce(sum(x.amount),0) INTO reversed FROM tycoon.finance x WHERE x.original_id=o.id AND x.seq<f.seq;
   PERFORM rpg.require(reversed+f.amount<=o.amount AND f.rate=o.rate AND f.eligible=o.eligible AND f.debit=o.credit AND f.credit=o.debit AND f.net_system<=0 AND -f.net_system<=f.gross_rebate AND f.debt_after=f.debt_before+f.gross_rebate+f.net_system,'refund calculation mismatch');
  END IF;
  IF f.net_system<>0 THEN
   SELECT * INTO STRICT sys FROM rpg_ledger.transfers WHERE id=f.system_id;
   PERFORM rpg.require(sys.id=tycoon.id_for(f.id,'system') AND sys.operation_id=op AND sys.revision=f.revision AND sys.denomination=f.currency AND sys.amount=abs(f.net_system) AND sys.debit=CASE WHEN f.net_system>0 THEN tr.issuer ELSE tr.beneficiary END AND sys.credit=CASE WHEN f.net_system>0 THEN tr.beneficiary ELSE tr.issuer END,'system transfer mismatch');
  END IF;
 END LOOP;
 -- Fail closed on raw ledger bypass involving the controlled group or system issuer once established.
 -- The dedicated genesis/funding/period adapters will need their own verified receipt links.
 IF EXISTS(SELECT 1 FROM tycoon.authority) THEN
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers t JOIN rpg_ledger.accounts a ON a.id=t.debit JOIN rpg_ledger.accounts b ON b.id=t.credit CROSS JOIN tycoon.authority p
   WHERE t.operation_id=op AND (tycoon.is_controlled(a.owner_id,p.principal) OR tycoon.is_controlled(b.owner_id,p.principal) OR EXISTS(SELECT 1 FROM tycoon.treasury x WHERE x.issuer IN (t.debit,t.credit)) OR EXISTS(SELECT 1 FROM tycoon.operating_segment sg JOIN rpg.operations ro ON ro.id=sg.operation_id WHERE sg.company=t.debit AND NOT sg.rebate_eligible AND coalesce(ro.committed_revision,(ro.request->>'expected_revision')::bigint+1)<=t.revision AND NOT EXISTS(SELECT 1 FROM tycoon.month_close mc WHERE mc.month_start=sg.month_start AND mc.revision<t.revision) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=sg.id AND ec.revision<t.revision)))
   AND NOT EXISTS(SELECT 1 FROM tycoon.finance f2 WHERE f2.operation_id=op AND t.id IN (f2.external_id,f2.system_id)) AND NOT tycoon.period_transfer_link(op,t.id) AND NOT tycoon.economic_transfer_link(op,t.id) AND NOT tycoon.title_transfer_link(op,t.id) AND NOT tycoon.equity_transfer_link(op,t.id) AND NOT tycoon.genesis_transfer_link(op,t.id) AND NOT tycoon.subsidiary_transfer_link(op,t.id) AND NOT tycoon.distribution_transfer_link(op,t.id) AND NOT tycoon.barter_transfer_link(op,t.id) AND NOT tycoon.generated_currency_link(op,t.id)),'unverified controlled ledger transfer');
 END IF;
 RETURN jsonb_build_object('status','ok','authority_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY principal),'[]') FROM tycoon.authority a WHERE operation_id=op)),'treasury_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY currency),'[]') FROM tycoon.treasury t WHERE operation_id=op)),'control_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY owner_id),'[]') FROM tycoon.control c WHERE operation_id=op)),'finance_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.seq),'[]') FROM tycoon.finance z WHERE z.operation_id=op)));
END $$;

CREATE OR REPLACE FUNCTION tycoon.condition_terms(v jsonb,p uuid,rev bigint,t bigint,op uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE b jsonb:=tycoon.condition_at(rev);a jsonb;prior uuid;kind_value text:=v->>'kind';prior_tick bigint;ft bigint;gain numeric;threshold numeric;total numeric;
 treatment rpg.records%ROWTYPE;activation tycoon.reward_activation%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;cf tycoon.conflict_receipt%ROWTYPE;ar uuid;risk_result jsonb;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','kind','prior_id','label','symptom','ordinary','from_tick','treatment_id','activation_fact','conflict_id','consent','basis'],ARRAY['principal','kind','prior_id','label','symptom','ordinary','from_tick','treatment_id','activation_fact','conflict_id','consent','basis']);
 PERFORM rpg.nonempty(v->>'basis');PERFORM rpg.require(v->>'principal'=p::text,'actual principal condition required');
 SELECT id INTO prior FROM tycoon.condition_step WHERE revision<rev ORDER BY revision DESC LIMIT 1;
 PERFORM rpg.require(prior IS NOT DISTINCT FROM nullif(v->>'prior_id','')::uuid,'condition history mismatch');
 SELECT coalesce((SELECT (o.receipt->>'tick')::bigint FROM rpg.operations o WHERE o.committed_revision<rev AND o.status='committed' ORDER BY o.committed_revision DESC LIMIT 1),0) INTO prior_tick;
 ft:=rpg.uint(v->'from_tick');PERFORM rpg.require(ft>=prior_tick AND ft<=t,'actual authorized condition interval required');
 PERFORM rpg.require((kind_value='rest' OR ft=t) AND (kind_value='rest' OR v->>'treatment_id'='') AND (kind_value='remedy' OR v->>'activation_fact'='') AND (kind_value IN('conflict','risk') OR v->>'conflict_id'=''),'unrelated condition inputs');
 IF kind_value='assess' THEN
  PERFORM rpg.require(b->>'label'='unassessed','assessment cannot reset established condition');
  a:=tycoon.condition_new(v->>'label',v->>'symptom',(v->>'ordinary')::boolean);
 ELSIF kind_value='exposure' THEN
  PERFORM rpg.require(tycoon.condition_rank(v->>'label')>tycoon.condition_rank(b->>'label') AND b->>'label'<>'unassessed','actual worsening condition required');
  a:=tycoon.condition_new(v->>'label',v->>'symptom',(v->>'ordinary')::boolean);
 ELSIF kind_value='rest' THEN
  PERFORM rpg.require(b->>'label' IN('impaired','injured','critical') AND v->'consent'='true'::jsonb AND ft<t AND v->>'label'=b->>'label' AND v->>'symptom'=b->>'symptom' AND v->'ordinary'=b->'ordinary','actual voluntary recovery interval and current symptoms required');
  IF b->>'label'='critical' OR b->>'label'='injured' OR b->'ordinary'<>'true'::jsonb THEN
   SELECT * INTO STRICT treatment FROM rpg.records WHERE id=nullif(v->>'treatment_id','')::uuid AND type='tycoon.treatment' AND entity_id=p AND NOT archived AND revision<rev;
   PERFORM rpg.require(treatment.data->>'condition_id'=coalesce(prior::text,'') AND treatment.data->>'symptom'=b->>'symptom' AND treatment.data->'adequate'='true'::jsonb,'actual adequate specific treatment required');
   PERFORM rpg.nonempty(treatment.data->>'basis');
  ELSE PERFORM rpg.require(v->>'treatment_id'='','ordinary rest does not require treatment');END IF;
  threshold:=CASE b->>'label' WHEN 'impaired' THEN 480 WHEN 'injured' THEN 2880 ELSE 10080 END;
  gain:=(t-ft)*tycoon.attribute_at('CON',rev,ft)/100;
  total:=(b->>'recovery_n')::numeric+gain;
  a:=CASE WHEN total>=threshold THEN tycoon.condition_new('healthy','',false) ELSE b||jsonb_build_object('recovery_n',total::text) END;
 ELSIF kind_value='remedy' THEN
  PERFORM rpg.require(v->'consent'='true'::jsonb,'actual voluntary remedy required');
  SELECT * INTO STRICT activation FROM tycoon.reward_activation WHERE fact_id=(v->>'activation_fact')::uuid AND operation_id=op AND revision=rev AND tick=t;
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=activation.delivery_id AND principal=p;
  PERFORM rpg.require((tycoon.remedy_kind(d.entry_id)='ordinary' AND b->>'label'='impaired' AND b->'ordinary'='true'::jsonb AND ((d.entry_id='R5-1-B' OR d.entry_id LIKE 'G-%') OR b->>'symptom' IN('ordinary fatigue','ordinary illness'))) OR (tycoon.remedy_kind(d.entry_id)='higher_order' AND b->>'label' IN('impaired','injured','critical') AND NOT(b->'ordinary'='true'::jsonb) AND v->>'label'='healthy'),'actual compatible ordinary or higher-order damage remedy required');
  ar:=activation.id;a:=tycoon.condition_new('healthy','',false);
 ELSIF kind_value='risk' THEN
  SELECT jsonb_build_object('before',ba.condition_before,'after',ba.condition_after,'failure',ba.assessment_snapshot->'failure_condition') INTO STRICT risk_result FROM tycoon.breakthrough_attempt ba WHERE ba.source_id=(v->>'conflict_id')::uuid AND ba.operation_id=op AND ba.revision=rev AND ba.tick=t AND ba.principal=p;
  PERFORM rpg.require(v->'consent'='true'::jsonb AND b=risk_result->'before' AND v->>'label'=risk_result#>>'{failure,label}' AND v->>'symptom'=risk_result#>>'{failure,symptom}' AND v->'ordinary'=risk_result#>'{failure,ordinary}','actual precommitted risk condition consequence required');
  a:=risk_result->'after';
 ELSIF kind_value='conflict' THEN
  SELECT * INTO STRICT cf FROM tycoon.conflict_receipt WHERE id=(v->>'conflict_id')::uuid AND operation_id=op AND revision=rev AND tick=t;
  PERFORM rpg.require(cf.principal=p AND cf.outcome->>'label'=v->>'label' AND cf.outcome->>'symptom'=v->>'symptom' AND cf.outcome->'ordinary'=v->'ordinary' AND tycoon.condition_rank(v->>'label')>tycoon.condition_rank(b->>'label'),'actual conflict injury consequence required');
  a:=tycoon.condition_new(v->>'label',v->>'symptom',(v->>'ordinary')::boolean);
 ELSE RAISE EXCEPTION 'unsupported condition transition' USING ERRCODE='22023';END IF;
 RETURN jsonb_build_object('prior_id',prior,'activation_id',ar,'before',b,'after',a);
END $$;

CREATE OR REPLACE FUNCTION tycoon.healing_allowed(ctx jsonb,delivery_ref uuid,fact_ref uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.reward_delivery d WHERE d.id=delivery_ref AND tycoon.remedy_kind(d.entry_id) IN('ordinary','higher_order') AND EXISTS(SELECT 1 FROM rpg.events e WHERE e.id=fact_ref AND e.type='tycoon.activation_fact' AND e.operation_id=(ctx->>'request_id')::uuid AND e.revision=(ctx->>'revision')::bigint AND e.data->>'delivery_id'=d.id::text))
$$;

CREATE OR REPLACE FUNCTION tycoon.condition_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;s tycoon.condition_step%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR s IN SELECT * FROM tycoon.condition_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=s.id AND type='tycoon.condition_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=s.tick;
  q:=tycoon.condition_terms(f.data,p,rev,s.tick,op);
  PERFORM rpg.require(s.principal=p AND s.revision=rev AND s.kind=f.data->>'kind' AND s.prior_id IS NOT DISTINCT FROM nullif(q->>'prior_id','')::uuid AND s.activation_id IS NOT DISTINCT FROM nullif(q->>'activation_id','')::uuid AND s.before_state=q->'before' AND s.after_state=q->'after' AND s.evidence=f.data,'condition receipt mismatch');
  IF s.kind='rest' THEN
   PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.activity a WHERE a.operation_id=op AND a.from_tick<s.tick AND a.to_tick>rpg.uint(f.data->'from_tick')) AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step c WHERE c.operation_id=op AND c.from_tick<s.tick AND c.to_tick>rpg.uint(f.data->'from_tick')),'no double-count active recovery time');
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.condition_step WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.condition_record') AND NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.operation_id=op AND (tycoon.remedy_kind(a.entry_id)='ordinary' OR (tycoon.remedy_kind(a.entry_id)='higher_order' AND tycoon.condition_at(rev)->>'label' IN('impaired','injured','critical'))) AND NOT EXISTS(SELECT 1 FROM tycoon.condition_step cs WHERE cs.activation_id=a.id AND cs.operation_id=op AND cs.kind='remedy')),'condition and exact healing coverage');
 RETURN jsonb_build_object('status','ok','condition',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.condition_step x WHERE operation_id=op)));
END $$;

CREATE OR REPLACE FUNCTION tycoon.world_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;wp tycoon.world_plan%ROWTYPE;wo tycoon.world_outcome%ROWTYPE;wf tycoon.world_fortune%ROWTYPE;fr rpg.events%ROWTYPE;tr rpg.tasks%ROWTYPE;dr rpg.draws%ROWTYPE; expected jsonb; auth jsonb;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR wp IN SELECT * FROM tycoon.world_plan WHERE operation_id=op LOOP
  SELECT * INTO STRICT fr FROM rpg.events WHERE id=wp.id AND type='tycoon.world_plan_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=wp.created_tick;
  SELECT * INTO STRICT tr FROM rpg.tasks WHERE id=wp.task_id;
  PERFORM tycoon.world_plan_validate(fr.data,tr,wp.created_tick);
  PERFORM rpg.require(wp.revision=rev AND wp.plan=fr.data AND wp.thread_id::text=fr.data->>'thread_id' AND wp.actor_id::text=fr.data->>'actor_id' AND wp.prior_plan IS NOT DISTINCT FROM nullif(fr.data->>'prior_plan','')::uuid AND wp.due_tick=tr.due_tick AND tr.data->>'source_id'=wp.id::text AND wp.task_snapshot=to_jsonb(tr) AND wp.authority=tycoon.world_authority(fr.data,req->'authorization',wp.created_tick),'world registration verification mismatch');
 END LOOP;
 FOR wo IN SELECT * FROM tycoon.world_outcome WHERE operation_id=op LOOP
  SELECT * INTO STRICT wp FROM tycoon.world_plan WHERE id=wo.plan_id;
  SELECT * INTO STRICT tr FROM rpg.tasks WHERE id=wp.task_id AND revision=rev;
  IF wo.kind='autonomous' THEN
   expected:=jsonb_build_object('status','resolved','plan_id',wp.id,'outcome',wp.plan->>'outcome','next_step',wp.plan->>'next_step');
   PERFORM rpg.require(wo.fact_id IS NULL AND tr.mode='module' AND wo.tick=wp.due_tick,'autonomous outcome identity mismatch');
   auth:=tycoon.world_authority(wp.plan,req->'authorization',wo.tick);
  ELSE
   SELECT * INTO STRICT fr FROM rpg.events WHERE id=wo.fact_id AND type='tycoon.world_resolution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=wo.tick;
   PERFORM rpg.require(fr.data->>'plan_id'=wp.id::text AND fr.data->>'kind'=wo.kind,'world resolution source mismatch');
   IF wo.kind='decision' THEN
    PERFORM rpg.require(tr.mode='gm' AND wp.plan->>'visibility'='immediate' AND wo.tick=wp.due_tick AND req#>'{authorization,scopes}'?'tycoon.reserved_decision','reserved resolution authority mismatch');
    expected:=jsonb_build_object('status','resolved','plan_id',wp.id,'outcome',fr.data->>'outcome','next_step',fr.data->>'next_step');
    auth:=tycoon.world_authority(wp.plan,req->'authorization',wo.tick);
   ELSE
    PERFORM rpg.require(req#>'{authorization,scopes}'?'tycoon.world_cancel' AND fr.data->>'outcome'='' AND fr.data->>'decision'='' AND fr.data->>'next_step'='','cancellation authority mismatch');
    expected:=jsonb_build_object('status','canceled','plan_id',wp.id);
    auth:=jsonb_build_object('kind','cancellation','mandate',tr.mandate);
   END IF;
  END IF;
  PERFORM rpg.require(wo.revision=rev AND wo.authority=auth AND wo.result=expected AND tr.resolution=CASE WHEN wo.kind='autonomous' THEN jsonb_build_object('kind','module','module','tycoon','action','tycoon.world_execute','result',expected) ELSE expected END AND tr.status=expected->>'status','actual world task resolution mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.tasks rt WHERE rt.type IN ('tycoon.world_milestone','tycoon.objective_milestone') AND rt.revision=rev AND
 NOT EXISTS(SELECT 1 FROM tycoon.world_plan pp WHERE pp.task_id=rt.id AND pp.operation_id=op AND rt.status='scheduled') AND
 NOT EXISTS(SELECT 1 FROM tycoon.world_outcome oo JOIN tycoon.world_plan pp ON pp.id=oo.plan_id WHERE pp.task_id=rt.id AND oo.operation_id=op AND rt.status IN ('resolved','canceled'))),'unregistered world task mutation');
 FOR wf IN SELECT * FROM tycoon.world_fortune WHERE operation_id=op LOOP
  SELECT * INTO STRICT fr FROM rpg.events WHERE id=wf.source_id AND type='tycoon.world_fortune_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=wf.tick;
  dr:=tycoon.read_draw(op,wf.source_id,'tycoon.world_fortune',1000000000,wf.draw_id);
  PERFORM rpg.require(wf.revision=rev AND wf.opportunity_key=fr.data->>'opportunity_key' AND wf.luck=tycoon.generator_luck(wf.tick,rev) AND wf.favorable=(dr.result<tycoon.binary(15,100,wf.luck)),'world fortune verification mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.world_plan WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.world_register') AND (SELECT count(*) FROM tycoon.world_fortune WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.world_fortune_check'),'world action coverage mismatch');
 RETURN jsonb_build_object('status','ok','plans',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.world_plan x WHERE operation_id=op)),'outcomes',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.plan_id),'[]') FROM tycoon.world_outcome x WHERE operation_id=op)),'fortune',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.source_id),'[]') FROM tycoon.world_fortune x WHERE operation_id=op)));
END $$;

CREATE OR REPLACE FUNCTION tycoon.world_fortune_check(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;roll jsonb;l numeric;ok boolean;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.world_fortune_check');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.world_fortune_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 PERFORM rpg.keys(f.data,ARRAY['opportunity_key','basis'],ARRAY['opportunity_key','basis']);PERFORM rpg.nonempty(f.data->>'opportunity_key');PERFORM rpg.nonempty(f.data->>'basis');
 l:=tycoon.generator_luck(t,(ctx->>'revision')::bigint);roll:=tycoon.day_draw(ctx,f.id,'tycoon.world_fortune',1000000000);ok:=(roll->>'result')::bigint<tycoon.binary(15,100,l);
 INSERT INTO tycoon.world_fortune VALUES(f.id,f.data->>'opportunity_key',op,rev,t,l,(roll->>'id')::uuid,ok);
 RETURN jsonb_build_object('status','checked','favorable',ok);
END $$;

ALTER TABLE tycoon.generated_spec ENABLE ROW LEVEL SECURITY;
ALTER TABLE tycoon.generated_currency ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.generated_spec FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.generated_currency FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES('tycoon.register_generated','tycoon','tycoon.register_generated(jsonb,jsonb)');
CREATE OR REPLACE FUNCTION tycoon.reward_recipient(d tycoon.reward_delivery,v jsonb) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE recipient uuid:=coalesce(nullif(v->>'recipient_id','')::uuid,d.principal);
BEGIN
 PERFORM rpg.require(recipient=d.principal OR (NOT tycoon.direct_reward(d.entry_id) AND tycoon.adapter_for(d.entry_id)->>'adapter' IN ('mastery_entitlement','method_entitlement')),'only transferable learner rewards may name another recipient');
 RETURN recipient;
END $$;

CREATE OR REPLACE FUNCTION tycoon.apply_adapter(ctx jsonb,delivery uuid,fact uuid,mode_value text,skill_ref uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE; activation_fact rpg.events%ROWTYPE; recipient uuid; outcome uuid; a jsonb; effect jsonb; activation uuid; i integer:=0; portion_value integer; min_rank integer; threshold numeric; prior_n numeric; delta numeric; before_w numeric; after_w numeric; rev bigint:=(ctx->>'revision')::bigint; tick_value bigint:=rpg.uint(ctx->'tick'); op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery;
 SELECT * INTO STRICT activation_fact FROM rpg.events WHERE id=fact;
 recipient:=tycoon.reward_recipient(d,activation_fact.data);
 outcome:=tycoon.reward_outcome(d,activation_fact);
 PERFORM rpg.require(recipient=d.principal OR EXISTS(SELECT 1 FROM rpg.entities WHERE id=recipient AND type='tycoon.actor' AND NOT archived),'actual willing learner identity required');
 a:=tycoon.adapter_for(d.entry_id);
 PERFORM rpg.require(a IS NOT NULL AND d.tick<=tick_value AND mode_value IN ('direct_mastery','voluntary') ,'invalid activation or replay');
 PERFORM rpg.require((mode_value='direct_mastery' AND a->>'adapter'='mastery_entitlement' AND tycoon.direct_reward(d.entry_id)) OR (mode_value='voluntary' AND (a->>'adapter' IN ('permanent_enhancement','consumable_delivery','mastery_entitlement','method_entitlement'))),'unsupported or automatic delivery-only activation');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.material_stock WHERE delivery_id=d.id) OR tycoon.material_quantitative(d.entry_id) OR tycoon.healing_allowed(ctx,d.id,fact) OR (tycoon.qualitative_material(d.entry_id) AND outcome IS NOT NULL),'qualitative material outcome requires its actual domain consumer; retain stock');
 SELECT count(*)::integer+1 INTO portion_value FROM tycoon.reward_activation WHERE delivery_id=d.id;
 PERFORM rpg.require(portion_value<=coalesce((SELECT portions FROM tycoon.material_stock WHERE delivery_id=d.id),1) AND NOT(a->>'adapter'='method_entitlement' AND tycoon.direct_reward(d.entry_id)) AND NOT(mode_value='voluntary' AND a->>'adapter'='mastery_entitlement' AND tycoon.direct_reward(d.entry_id)),'actual unused portion or voluntary entitlement required');
 IF a?'minimum_rank' AND recipient=d.principal THEN
  PERFORM rpg.require(skill_ref IS NOT NULL AND EXISTS(SELECT 1 FROM tycoon.skill_registry WHERE id=skill_ref AND principal=d.principal),'actual registered mastery scope required');
 ELSE PERFORM rpg.require(skill_ref IS NULL,'unexpected mastery scope'); END IF;
 -- Quantitative effects are persisted as immutable exact facts, not arbitrary GM-supplied numbers.
 -- Qualitative capabilities still require the actual delivery/activation evidence and domain consumer.
 activation:=tycoon.id_for(d.id,CASE WHEN portion_value=1 THEN 'activation' ELSE 'activation:'||portion_value END);
 INSERT INTO tycoon.reward_activation VALUES(activation,d.id,d.entry_id,d.adapter_digest,mode_value,fact,op,rev,tick_value,skill_ref,portion_value);
 FOR effect IN SELECT value FROM jsonb_array_elements(a->'mechanical_effects') LOOP
  i:=i+1;
  INSERT INTO tycoon.reward_effect VALUES(activation,i,effect->>'domain',effect->>'target',effect->>'operation',tycoon.decimal(effect->'value'));
 END LOOP;
 IF a?'minimum_rank' AND recipient=d.principal THEN
  min_rank:=(a->>'minimum_rank')::integer; threshold:=power(10::numeric,min_rank-1)*12000;
  prior_n:=tycoon.prior_numerator('learning',skill_ref::text,rev);
  delta:=greatest(0,threshold-prior_n);
  PERFORM rpg.require(tycoon.direct_reward(d.entry_id) OR delta>0,'select a distinct eligible mastery specialty');
  before_w:=tycoon.work_fixed('learning',prior_n); after_w:=tycoon.work_fixed('learning',prior_n+delta);
  INSERT INTO tycoon.mastery_award VALUES(activation,skill_ref,delta,before_w,after_w,rev,tick_value);
  PERFORM tycoon.settle_mastery(ctx,d.principal,skill_ref,activation,before_w,after_w,activation);
 END IF;
 IF a->>'adapter'='method_entitlement' THEN PERFORM tycoon.comprehend_reward(ctx,d.id,activation);END IF;
 RETURN activation;
END $$;

CREATE OR REPLACE FUNCTION tycoon.comprehend_reward(ctx jsonb,delivery_ref uuid,activation_ref uuid DEFAULT NULL) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE;f rpg.events%ROWTYPE;recipient uuid;method_ref uuid;m jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery_ref;
 IF tycoon.adapter_for(d.entry_id)->>'adapter'<>'method_entitlement' THEN RETURN;END IF;
 IF activation_ref IS NULL AND NOT tycoon.direct_reward(d.entry_id) THEN RETURN;END IF;
 PERFORM rpg.require((activation_ref IS NULL AND d.operation_id=op AND tycoon.direct_reward(d.entry_id)) OR (activation_ref IS NOT NULL AND NOT tycoon.direct_reward(d.entry_id) AND EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.id=activation_ref AND a.delivery_id=d.id AND a.operation_id=op AND a.mode='voluntary')),'actual direct comprehension or voluntary archive use required');
 recipient:=d.principal;method_ref:=d.actual_record;
 IF activation_ref IS NOT NULL THEN
  SELECT e.* INTO STRICT f FROM rpg.events e JOIN tycoon.reward_activation a ON a.fact_id=e.id WHERE a.id=activation_ref;
  recipient:=tycoon.reward_recipient(d,f.data);
  IF recipient<>d.principal THEN method_ref:=tycoon.reward_outcome(d,f);END IF;
 END IF;
 m:=tycoon.reward_method_terms(d.entry_id);
 INSERT INTO tycoon.method_comprehension VALUES(d.id,recipient,method_ref,d.entry_id,activation_ref,op,rev,t,tycoon.catalog_entry(d.entry_id)->>'effect',m);
 IF recipient=d.principal AND m IS NOT NULL THEN INSERT INTO tycoon.cultivation_method VALUES(method_ref,recipient,m,op,rev);END IF;
END $$;

CREATE OR REPLACE FUNCTION tycoon.comprehension_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;c tycoon.method_comprehension%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;s tycoon.material_stock%ROWTYPE;f rpg.events%ROWTYPE;recipient uuid;method_ref uuid;m jsonb;
BEGIN
 FOR c IN SELECT * FROM tycoon.method_comprehension WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=c.delivery_id;
  recipient:=d.principal;method_ref:=d.actual_record;
  IF c.activation_id IS NOT NULL THEN
   SELECT e.* INTO STRICT f FROM rpg.events e JOIN tycoon.reward_activation a ON a.fact_id=e.id WHERE a.id=c.activation_id;
   recipient:=tycoon.reward_recipient(d,f.data);
   IF recipient<>d.principal THEN method_ref:=tycoon.reward_outcome(d,f);END IF;
  END IF;
  m:=tycoon.reward_method_terms(d.entry_id);
  PERFORM rpg.require(c.principal=recipient AND c.method_id=method_ref AND c.entry_id=d.entry_id AND c.revision=rev AND c.catalog_effect=tycoon.catalog_entry(d.entry_id)->>'effect' AND c.terms IS NOT DISTINCT FROM m AND ((tycoon.direct_reward(d.entry_id) AND c.activation_id IS NULL AND d.operation_id=op AND c.tick=d.tick) OR (NOT tycoon.direct_reward(d.entry_id) AND EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.id=c.activation_id AND a.delivery_id=d.id AND a.operation_id=op AND a.tick=c.tick))) AND (recipient<>d.principal OR m IS NULL OR EXISTS(SELECT 1 FROM tycoon.cultivation_method cm WHERE cm.id=c.method_id AND cm.principal=c.principal AND cm.terms=m AND cm.operation_id=op)),'exact method comprehension evidence');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd WHERE rd.operation_id=op AND tycoon.adapter_for(rd.entry_id)->>'adapter'='method_entitlement' AND tycoon.direct_reward(rd.entry_id) AND NOT EXISTS(SELECT 1 FROM tycoon.method_comprehension x WHERE x.delivery_id=rd.id AND x.operation_id=op)) AND NOT EXISTS(SELECT 1 FROM tycoon.reward_activation a WHERE a.operation_id=op AND tycoon.adapter_for(a.entry_id)->>'adapter'='method_entitlement' AND NOT EXISTS(SELECT 1 FROM tycoon.method_comprehension x WHERE x.activation_id=a.id AND x.operation_id=op)),'method comprehension coverage');
 FOR s IN SELECT * FROM tycoon.material_stock WHERE operation_id=op LOOP
  SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=s.delivery_id AND operation_id=op;
  PERFORM rpg.require(s.principal=d.principal AND s.entry_id=d.entry_id AND s.portions=tycoon.portion_count(d.entry_id) AND s.revision=rev AND s.tick=d.tick AND tycoon.catalog_entry(d.entry_id)->>'family'='material','exact material stock delivery');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd WHERE rd.operation_id=op AND tycoon.catalog_entry(rd.entry_id)->>'family'='material' AND NOT EXISTS(SELECT 1 FROM tycoon.material_stock st WHERE st.delivery_id=rd.id AND st.operation_id=op)),'material stock coverage');
 RETURN jsonb_build_object('status','ok','comprehension',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.delivery_id),'[]') FROM tycoon.method_comprehension x WHERE operation_id=op)),'materials',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.delivery_id),'[]') FROM tycoon.material_stock x WHERE operation_id=op)));
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
