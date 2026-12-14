-- TESTING-ONLY integration slice. Never install in a live campaign.
-- Run inside a transaction with pinned core/ledger. Load catalog via psql variable catalog.
CREATE SCHEMA tycoon;
REVOKE ALL ON SCHEMA tycoon FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA tycoon REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA tycoon REVOKE ALL ON TABLES FROM PUBLIC;
CREATE TABLE tycoon.catalog (singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton), doc jsonb NOT NULL);
INSERT INTO tycoon.catalog(doc) VALUES(:'catalog'::jsonb);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.catalog FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
CREATE TABLE tycoon.grants (
 credit_id uuid PRIMARY KEY REFERENCES rpg.records(id), owner_id uuid NOT NULL REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id), revision bigint NOT NULL,
 class text NOT NULL, luck text NOT NULL, config_digest text NOT NULL, pool_digest text NOT NULL,
 owned jsonb NOT NULL, rarity_id uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),
 family_id uuid UNIQUE NOT NULL REFERENCES rpg.draws(id), entry_draw_id uuid UNIQUE NOT NULL REFERENCES rpg.draws(id),
 rarity_index bigint UNIQUE NOT NULL, entry_id text NOT NULL, quantity integer NOT NULL CHECK(quantity>0)
);
CREATE INDEX grant_owner_order ON tycoon.grants(owner_id,rarity_index);
CREATE TABLE tycoon.payments (
 intent_id uuid PRIMARY KEY REFERENCES rpg.records(id), operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 revision bigint NOT NULL, debit uuid NOT NULL REFERENCES rpg_ledger.accounts(id), credit uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 amount numeric NOT NULL CHECK(amount>0), eligible boolean NOT NULL, rebate_debit uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 rebate_credit uuid NOT NULL REFERENCES rpg_ledger.accounts(id), transfer_id uuid NOT NULL UNIQUE REFERENCES rpg_ledger.transfers(id),
 rebate_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id), rebate numeric NOT NULL CHECK(rebate>=0)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.grants FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.payments FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
ALTER TABLE tycoon.catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE tycoon.grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE tycoon.payments ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION tycoon.stable_id(source uuid,domain text) RETURNS uuid LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT md5(source::text||':tycoon.fixture.v1:'||domain)::uuid
$$;
CREATE FUNCTION tycoon.decimal(p jsonb) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(jsonb_typeof(p)='string' AND p#>>'{}'~'^(0|[1-9][0-9]*)(\.[0-9]+)?$' AND length(p#>>'{}')<=100,'invalid exact decimal');
 RETURN (p#>>'{}')::numeric;
END $$;
CREATE FUNCTION tycoon.validate(ctx jsonb,cfg jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p jsonb;
BEGIN
 SELECT doc INTO STRICT p FROM tycoon.catalog;
 PERFORM rpg.keys(cfg,ARRAY['mode','pool_digest'],ARRAY['mode','pool_digest']);
 PERFORM rpg.require(cfg->>'mode'='isolated-fixture-only' AND cfg->>'pool_digest'=rpg.digest(p),'fixture config or catalog pin mismatch');
 PERFORM rpg.require(p->>'version'='1' AND jsonb_array_length(p->'tiers')=9 AND jsonb_array_length(p->'families')=9,'invalid axes');
 PERFORM rpg.require((SELECT count(*)=162 AND count(DISTINCT e->>'id')=162 FROM jsonb_array_elements(p->'entries') e),'entry identity');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(p->'tiers') t CROSS JOIN jsonb_array_elements_text(p->'families') f WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p->'entries') e WHERE e->>'tier'=t AND e->>'family'=f AND e->>'repeat'='stackable independent instance')),'cell exhaustion');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p->'entries') e WHERE NOT(e ?& ARRAY['id','tier','family','name','effect','weight','quantity','repeat','activation','limits','duration','scope']) OR NOT(p->'tiers'?(e->>'tier')) OR NOT(p->'families'?(e->>'family')) OR e->>'repeat' NOT IN ('unique','stackable independent instance') OR jsonb_typeof(e->'weight')<>'number' OR (e->>'weight')!~'^[1-9][0-9]*$' OR jsonb_typeof(e->'quantity')<>'number' OR (e->>'quantity')!~'^[1-9][0-9]*$'),'invalid entry');
 RETURN '{"status":"ok"}';
END $$;
CREATE FUNCTION tycoon.fixture_guard(ctx jsonb,action_name text) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.installation i WHERE i.id=(ctx->>'installation_id')::uuid AND i.lifecycle='testing' AND i.config_digest=ctx->>'config_digest' AND i.config->'modules'->'tycoon'->'config'->>'mode'='isolated-fixture-only') AND (ctx#>'{authorization,scopes}')?action_name,'fixture/testing authority required');
END $$;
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
CREATE FUNCTION tycoon.owned_before(owner uuid,idx bigint) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(jsonb_agg(DISTINCT g.entry_id ORDER BY g.entry_id),'[]'::jsonb)
 FROM tycoon.grants g CROSS JOIN tycoon.catalog c
 WHERE g.owner_id=owner AND g.rarity_index<idx AND EXISTS(SELECT 1 FROM jsonb_array_elements(c.doc->'entries') e WHERE e->>'id'=g.entry_id AND e->>'repeat'='unique')
$$;
CREATE FUNCTION tycoon.entry_weights(e jsonb) RETURNS bigint[] LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT array_agg((v->>'weight')::bigint ORDER BY ord) FROM jsonb_array_elements(e) WITH ORDINALITY x(v,ord)
$$;
CREATE FUNCTION tycoon.draw(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE c rpg.records%ROWTYPE; p jsonb; snapshot jsonb; rr jsonb; fr jsonb; er jsonb; elig jsonb; chosen jsonb; weights bigint[]; bound bigint; idx bigint; g tycoon.grants%ROWTYPE; cls text; luck numeric;
BEGIN
 PERFORM tycoon.fixture_guard(ctx,'tycoon.draw');
 PERFORM rpg.keys(d,ARRAY['credit_id'],ARRAY['credit_id']);
 SELECT * INTO STRICT c FROM rpg.records WHERE id=(d->>'credit_id')::uuid AND type='tycoon.fixture_credit' AND visibility='private' AND NOT archived;
 PERFORM rpg.require(c.entity_id IS NOT NULL AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=c.entity_id AND NOT archived) AND NOT EXISTS(SELECT 1 FROM tycoon.grants WHERE credit_id=c.id),'invalid or consumed fixture credit');
 PERFORM rpg.keys(c.data,ARRAY['class','luck'],ARRAY['class','luck']);
 cls:=c.data->>'class'; luck:=tycoon.decimal(c.data->'luck');
 SELECT doc INTO STRICT p FROM tycoon.catalog;
 PERFORM rpg.require(ctx#>>'{module_config,pool_digest}'=rpg.digest(p),'catalog digest mismatch');
 SELECT next_index INTO STRICT idx FROM rpg.streams WHERE name='tycoon.rarity' FOR UPDATE;
 snapshot:=tycoon.owned_before(c.entity_id,idx);
 weights:=tycoon.rarity(cls,luck);
 rr:=rpg.draw((ctx->>'request_id')::uuid,tycoon.stable_id(c.id,'rarity'),'tycoon.rarity','fixture credit '||c.id,1000000000,ctx->>'config_digest');
 fr:=rpg.draw((ctx->>'request_id')::uuid,tycoon.stable_id(c.id,'family'),'tycoon.family','fixture credit '||c.id,10000,ctx->>'config_digest');
 elig:=tycoon.eligible(p,tycoon.pick(weights,(rr->>'result')::bigint),tycoon.pick(ARRAY[1300,1000,1400,1300,1200,1100,1000,900,800]::bigint[],(fr->>'result')::bigint),snapshot);
 weights:=tycoon.entry_weights(elig); SELECT sum(x) INTO bound FROM unnest(weights) x;
 er:=rpg.draw((ctx->>'request_id')::uuid,tycoon.stable_id(c.id,'entry'),'tycoon.entry','fixture credit '||c.id,bound,ctx->>'config_digest');
 chosen:=elig->tycoon.pick(weights,(er->>'result')::bigint);
 INSERT INTO tycoon.grants VALUES(c.id,c.entity_id,(ctx->>'request_id')::uuid,(ctx->>'revision')::bigint,cls,c.data->>'luck',ctx->>'config_digest',rpg.digest(p),snapshot,(rr->>'id')::uuid,(fr->>'id')::uuid,(er->>'id')::uuid,idx,chosen->>'id',(chosen->>'quantity')::integer) RETURNING * INTO g;
 RETURN jsonb_build_object('credit_id',c.id,'grant_digest',rpg.digest(to_jsonb(g)),'delivery','pending','activation','not_activated');
END $$;
CREATE FUNCTION tycoon.payment(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE intent rpg.records%ROWTYPE; a rpg_ledger.accounts%ROWTYPE; b rpg_ledger.accounts%ROWTYPE; rb rpg_ledger.accounts%ROWTYPE; rc rpg_ledger.accounts%ROWTYPE; v jsonb; amount numeric; rebate numeric; eligible boolean; x uuid; y uuid; g tycoon.payments%ROWTYPE;
BEGIN
 PERFORM tycoon.fixture_guard(ctx,'tycoon.payment');
 PERFORM rpg.keys(d,ARRAY['intent_id'],ARRAY['intent_id']);
 SELECT * INTO STRICT intent FROM rpg.records WHERE id=(d->>'intent_id')::uuid AND type='tycoon.fixture_payment' AND NOT archived AND visibility='private';
 v:=intent.data; PERFORM rpg.keys(v,ARRAY['debit','credit','amount','rebate_debit','rebate_credit','eligible','mandate'],ARRAY['debit','credit','amount','rebate_debit','rebate_credit','eligible','mandate']);
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.payments WHERE intent_id=intent.id) AND (ctx#>'{authorization,mandates}')?(v->>'mandate') AND jsonb_typeof(v->'eligible')='boolean','consumed or unauthorized intent');
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'debit')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'credit')::uuid;
 SELECT * INTO STRICT rb FROM rpg_ledger.accounts WHERE id=(v->>'rebate_debit')::uuid;
 SELECT * INTO STRICT rc FROM rpg_ledger.accounts WHERE id=(v->>'rebate_credit')::uuid;
 amount:=tycoon.decimal(v->'amount'); eligible:=(v->>'eligible')::boolean;
 PERFORM rpg.require(a.owner_id=intent.entity_id AND a.nonnegative AND a.id<>b.id AND a.denomination=b.denomination AND a.denomination=rb.denomination AND a.denomination=rc.denomination AND rb.id<>rc.id AND rb.id<>a.id AND rb.id<>b.id AND rb.owner_id<>a.owner_id AND rb.owner_id<>b.owner_id AND rb.owner_id<>rc.owner_id AND (NOT eligible OR (a.owner_id<>b.owner_id AND rc.owner_id<>b.owner_id)),'fixture account policy');
 -- Fixture-only GM attestation for external/controlled classification. Production policy/mandate derivation outstanding.
 x:=tycoon.stable_id(intent.id,'external'); rebate:=CASE WHEN eligible THEN amount*2 ELSE 0 END;
 PERFORM rpg.module_action('ledger.transfer',ctx,jsonb_build_object('id',x,'debit',a.id,'credit',b.id,'amount',v->>'amount'));
 IF rebate>0 THEN
  y:=tycoon.stable_id(intent.id,'rebate');
  PERFORM rpg.module_action('ledger.transfer',ctx,jsonb_build_object('id',y,'debit',rb.id,'credit',rc.id,'amount',rebate::text));
 END IF;
 INSERT INTO tycoon.payments VALUES(intent.id,(ctx->>'request_id')::uuid,(ctx->>'revision')::bigint,a.id,b.id,amount,eligible,rb.id,rc.id,x,y,rebate) RETURNING * INTO g;
 RETURN jsonb_build_object('intent_id',intent.id,'settlement_digest',rpg.digest(to_jsonb(g)));
END $$;
CREATE FUNCTION tycoon.verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE p jsonb; g tycoon.grants%ROWTYPE; a rpg.draws%ROWTYPE; b rpg.draws%ROWTYPE; c rpg.draws%ROWTYPE; elig jsonb; chosen jsonb; w bigint[]; bound bigint; pay tycoon.payments%ROWTYPE; x rpg_ledger.transfers%ROWTYPE; y rpg_ledger.transfers%ROWTYPE; op uuid:=(args->>'request_id')::uuid;
BEGIN
 SELECT doc INTO STRICT p FROM tycoon.catalog;
 FOR g IN SELECT * FROM tycoon.grants WHERE operation_id=op LOOP
  SELECT * INTO STRICT a FROM rpg.draws WHERE id=g.rarity_id;
  SELECT * INTO STRICT b FROM rpg.draws WHERE id=g.family_id;
  SELECT * INTO STRICT c FROM rpg.draws WHERE id=g.entry_draw_id;
  PERFORM rpg.require(g.pool_digest=rpg.digest(p) AND g.owned=tycoon.owned_before(g.owner_id,g.rarity_index) AND a.draw_index=g.rarity_index AND a.id=tycoon.stable_id(g.credit_id,'rarity') AND b.id=tycoon.stable_id(g.credit_id,'family') AND c.id=tycoon.stable_id(g.credit_id,'entry') AND a.stream='tycoon.rarity' AND b.stream='tycoon.family' AND c.stream='tycoon.entry' AND a.operation_id=op AND b.operation_id=op AND c.operation_id=op AND a.config_digest=g.config_digest AND b.config_digest=g.config_digest AND c.config_digest=g.config_digest AND a.upper_bound=1000000000 AND b.upper_bound=10000 AND a.purpose='fixture credit '||g.credit_id AND b.purpose=a.purpose AND c.purpose=a.purpose,'nested draw verification');
  elig:=tycoon.eligible(p,tycoon.pick(tycoon.rarity(g.class,g.luck::numeric),a.result),tycoon.pick(ARRAY[1300,1000,1400,1300,1200,1100,1000,900,800]::bigint[],b.result),g.owned);
  w:=tycoon.entry_weights(elig); SELECT sum(i) INTO bound FROM unnest(w) i;
  chosen:=elig->tycoon.pick(w,c.result);
  PERFORM rpg.require(c.upper_bound=bound AND g.entry_id=chosen->>'id' AND g.quantity=(chosen->>'quantity')::integer,'grant mapping mismatch');
 END LOOP;
 FOR pay IN SELECT * FROM tycoon.payments WHERE operation_id=op LOOP
  SELECT * INTO STRICT x FROM rpg_ledger.transfers WHERE id=pay.transfer_id;
  PERFORM rpg.require(x.operation_id=op AND x.revision=pay.revision AND x.debit=pay.debit AND x.credit=pay.credit AND x.amount=pay.amount AND x.id=tycoon.stable_id(pay.intent_id,'external') AND pay.rebate=CASE WHEN pay.eligible THEN pay.amount*2 ELSE 0 END,'settlement mismatch');
  IF pay.eligible THEN
   SELECT * INTO STRICT y FROM rpg_ledger.transfers WHERE id=pay.rebate_id;
   PERFORM rpg.require(y.operation_id=op AND y.revision=pay.revision AND y.debit=pay.rebate_debit AND y.credit=pay.rebate_credit AND y.amount=pay.rebate AND y.id=tycoon.stable_id(pay.intent_id,'rebate'),'rebate mismatch');
  ELSE PERFORM rpg.require(pay.rebate_id IS NULL,'ineligible rebate'); END IF;
 END LOOP;
 RETURN jsonb_build_object('status','ok','grants_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(gg) ORDER BY gg.credit_id),'[]') FROM tycoon.grants gg WHERE gg.operation_id=op)),'payments_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(pp) ORDER BY pp.intent_id),'[]') FROM tycoon.payments pp WHERE pp.operation_id=op)));
END $$;
INSERT INTO rpg.modules VALUES('tycoon','0.1.0-fixture','tycoon.validate(jsonb,jsonb)','tycoon.verify(jsonb,jsonb)');
INSERT INTO rpg.handlers VALUES('tycoon.draw','tycoon','tycoon.draw(jsonb,jsonb)'),('tycoon.payment','tycoon','tycoon.payment(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
