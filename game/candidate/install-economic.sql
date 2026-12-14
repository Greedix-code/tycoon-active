-- Phase 9F: exact multi-currency exchange, explicit genesis funding, and prospective control lifecycle.
-- Candidate-only; no live installation or campaign origin is created here.
CREATE TABLE tycoon.control_change(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),organization uuid NOT NULL REFERENCES rpg.entities(id),
 principal uuid NOT NULL REFERENCES rpg.entities(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 revision bigint NOT NULL,tick bigint NOT NULL,prior_control boolean NOT NULL,controlled boolean NOT NULL,
 fraction numeric NOT NULL CHECK(fraction BETWEEN 0 AND 1),evidence jsonb NOT NULL
);
CREATE INDEX control_change_org ON tycoon.control_change(organization,revision DESC);
CREATE FUNCTION tycoon.control_at(owner uuid,p uuid,rev bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT owner=p OR coalesce((SELECT x.controlled FROM tycoon.control_change x WHERE x.organization=owner AND x.principal=p AND x.revision<=rev ORDER BY x.revision DESC LIMIT 1),
 EXISTS(SELECT 1 FROM tycoon.control x JOIN rpg.operations o ON o.id=x.operation_id WHERE x.owner_id=owner AND (o.committed_revision<=rev OR (o.committed_revision IS NULL AND (o.request->>'expected_revision')::bigint+1<=rev))))
$$;
CREATE OR REPLACE FUNCTION tycoon.is_controlled(owner uuid,p uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT tycoon.control_at(owner,p,9223372036854775807)
$$;
CREATE FUNCTION tycoon.control_terms(v jsonb,p uuid) RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE organization uuid;fraction numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','organization','ownership_fraction','control_basis','basis'],ARRAY['principal','organization','ownership_fraction','control_basis','basis']);
 PERFORM rpg.nonempty(v->>'basis');organization:=(v->>'organization')::uuid;fraction:=tycoon.decimal(v->'ownership_fraction');
 PERFORM rpg.require(v->>'principal'=p::text AND organization<>p AND fraction<=1 AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=organization AND e.type='tycoon.organization' AND NOT archived) AND NOT EXISTS(SELECT 1 FROM tycoon.treasury t JOIN rpg_ledger.accounts a ON a.id=t.issuer WHERE a.owner_id=organization),'actual eligible organization required');
 PERFORM rpg.require((v->>'control_basis'='majority' AND fraction>0.5) OR (v->>'control_basis'='verified_governance') OR (v->>'control_basis'='no_control' AND fraction<=0.5),'invalid control basis');
 RETURN v->>'control_basis'<>'no_control';
END $$;
CREATE FUNCTION tycoon.change_control(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;org uuid;prior_value boolean;new_value boolean;rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.change_control');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.control_change_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 org:=(f.data->>'organization')::uuid;PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.equity_step WHERE organization=org),'settled equity requires explicit equity exchange, not governance shortcut');prior_value:=tycoon.control_at(org,p,rev-1);new_value:=tycoon.control_terms(f.data,p);
 -- Do not rewrite or discard committed operating obligations; resolve affected periods first.
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.operating_segment s JOIN rpg_ledger.accounts a ON a.id=s.company JOIN rpg_ledger.accounts b ON b.id=s.customer JOIN rpg_ledger.accounts c ON c.id=s.vendor WHERE org IN (a.owner_id,b.owner_id,c.owner_id) AND NOT EXISTS(SELECT 1 FROM tycoon.month_close m WHERE m.month_start=s.month_start) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=s.id)),'control change requires settlement of affected open operating segments');
 INSERT INTO tycoon.control_change VALUES(f.id,org,p,op,rev,t,prior_value,new_value,tycoon.decimal(f.data->'ownership_fraction'),f.data);
 RETURN jsonb_build_object('status','recorded','organization',org,'controlled',new_value);
END $$;
-- Actual denomination recognition, never a fabricated conversion or initial grant.
CREATE FUNCTION tycoon.recognize_currency(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE;b rpg_ledger.accounts%ROWTYPE;p uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.recognize_currency');PERFORM rpg.keys(d,ARRAY['beneficiary','issuer'],ARRAY['beneficiary','issuer']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(d->>'beneficiary')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(d->>'issuer')::uuid;
 PERFORM rpg.require(a.owner_id=p AND a.nonnegative AND NOT b.nonnegative AND NOT tycoon.is_controlled(b.owner_id,p) AND a.denomination=b.denomination AND a.id<>b.id,'invalid denomination treasury');
 INSERT INTO tycoon.treasury VALUES(a.denomination,a.id,b.id,(ctx->>'request_id')::uuid);
 RETURN jsonb_build_object('status','recognized','currency',a.denomination);
END $$;
CREATE TABLE tycoon.fx_settlement(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 principal uuid NOT NULL REFERENCES rpg.entities(id),sell_account uuid NOT NULL REFERENCES rpg_ledger.accounts(id),buy_account uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 dealer_sell uuid NOT NULL REFERENCES rpg_ledger.accounts(id),dealer_buy uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 sell_amount numeric NOT NULL CHECK(sell_amount>0),buy_amount numeric NOT NULL CHECK(buy_amount>0),
 sell_transfer uuid UNIQUE NOT NULL REFERENCES rpg_ledger.transfers(id),buy_transfer uuid UNIQUE NOT NULL REFERENCES rpg_ledger.transfers(id),
 authority_snapshot jsonb NOT NULL,evidence jsonb NOT NULL
);
CREATE FUNCTION tycoon.fx_terms(v jsonb,p uuid,rev bigint) RETURNS numeric LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE;b rpg_ledger.accounts%ROWTYPE;c rpg_ledger.accounts%ROWTYPE;d rpg_ledger.accounts%ROWTYPE;
 sold numeric;rate_num numeric;rate_den numeric;dp integer;received numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['sell_account','buy_account','dealer_sell','dealer_buy','sell_amount','rate_numerator','rate_denominator','quote_key','basis','actor','mandate'],ARRAY['sell_account','buy_account','dealer_sell','dealer_buy','sell_amount','rate_numerator','rate_denominator','quote_key','basis','actor','mandate']);
 PERFORM rpg.nonempty(v->>'quote_key');PERFORM rpg.nonempty(v->>'basis');
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'sell_account')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'buy_account')::uuid;
 SELECT * INTO STRICT c FROM rpg_ledger.accounts WHERE id=(v->>'dealer_sell')::uuid;
 SELECT * INTO STRICT d FROM rpg_ledger.accounts WHERE id=(v->>'dealer_buy')::uuid;
 PERFORM rpg.require(a.owner_id=b.owner_id AND tycoon.control_at(a.owner_id,p,rev) AND a.nonnegative AND b.nonnegative AND c.owner_id=d.owner_id AND NOT tycoon.control_at(c.owner_id,p,rev) AND c.nonnegative AND d.nonnegative AND a.denomination=c.denomination AND b.denomination=d.denomination AND a.denomination<>b.denomination AND NOT EXISTS(SELECT 1 FROM tycoon.treasury t WHERE t.issuer IN(a.id,b.id,c.id,d.id)),'invalid independent FX accounts');
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=a.denomination) AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=b.denomination),'unrecognized actual denomination');
 sold:=tycoon.decimal(v->'sell_amount');rate_num:=tycoon.minor(v->'rate_numerator');rate_den:=tycoon.minor(v->'rate_denominator');
 SELECT (config#>'{modules,ledger,config,denominations}'->>b.denomination)::integer INTO STRICT dp FROM rpg.installation;
 PERFORM rpg.require(sold>0 AND rate_num>0 AND rate_den>0,'positive exact exchange terms required');
 received:=trunc(tycoon.round_minor(sold*rate_num*power(10::numeric,dp),rate_den)/power(10::numeric,dp),dp);
 PERFORM rpg.require(received>0,'zero rounded receipt');RETURN received;
END $$;
CREATE FUNCTION tycoon.fx(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;v jsonb;p uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
 a uuid;b uuid;c uuid;e uuid;sold numeric;received numeric;actor uuid;mid uuid;auth jsonb;st uuid;bt uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.fx');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.fx_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;received:=tycoon.fx_terms(v,p,rev);sold:=tycoon.decimal(v->'sell_amount');
 a:=(v->>'sell_account')::uuid;b:=(v->>'buy_account')::uuid;c:=(v->>'dealer_sell')::uuid;e:=(v->>'dealer_buy')::uuid;actor:=(v->>'actor')::uuid;mid:=nullif(v->>'mandate','')::uuid;
 PERFORM rpg.require(tycoon.available(a)>=sold AND tycoon.balance(e)>=received,'unfunded actual exchange');
 auth:=tycoon.mandate_snapshot(ctx,p,actor,a,'tycoon.fx',mid);
 -- Credit leg also must be in mandate scope when delegated.
 IF mid IS NOT NULL THEN PERFORM tycoon.mandate_snapshot(ctx,p,actor,b,'tycoon.fx',mid);END IF;
 st:=tycoon.transfer(ctx,f.id,'fx-sell',a,c,sold);bt:=tycoon.transfer(ctx,f.id,'fx-buy',e,b,received);
 INSERT INTO tycoon.fx_settlement VALUES(f.id,op,rev,t,p,a,b,c,e,sold,received,st,bt,auth,v);
 RETURN jsonb_build_object('status','settled','sold',sold::text,'received',received::text);
END $$;
CREATE TABLE tycoon.opening_grant(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),principal uuid NOT NULL REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,transfer_id uuid UNIQUE NOT NULL REFERENCES rpg_ledger.transfers(id)
);
CREATE FUNCTION tycoon.opening_cash(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;tr tycoon.treasury%ROWTYPE;tid uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.opening_cash');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency='CR';
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.opening_cash_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=0;
 PERFORM rpg.keys(f.data,ARRAY['principal','basis'],ARRAY['principal','basis']);PERFORM rpg.nonempty(f.data->>'basis');
 PERFORM rpg.require(rpg.uint(ctx->'tick')=0 AND (ctx#>'{authorization,scopes}')?'tycoon.genesis' AND f.data->>'principal'=p::text AND EXISTS(SELECT 1 FROM tycoon.origin o WHERE o.principal=p) AND NOT EXISTS(SELECT 1 FROM tycoon.opening_grant),'one-time explicitly authorized opening grant required');
 tid:=tycoon.transfer(ctx,f.id,'opening-cash',tr.issuer,tr.beneficiary,100000);
 INSERT INTO tycoon.opening_grant VALUES(true,f.id,p,op,rev,tid);
 RETURN jsonb_build_object('status','granted','amount','100000','currency','CR');
END $$;
CREATE FUNCTION tycoon.economic_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.fx_settlement x WHERE x.operation_id=op AND tid IN(x.sell_transfer,x.buy_transfer))
 OR EXISTS(SELECT 1 FROM tycoon.opening_grant x WHERE x.operation_id=op AND tid=x.transfer_id)
$$;
CREATE FUNCTION tycoon.economic_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;p uuid;x tycoon.fx_settlement%ROWTYPE;c tycoon.control_change%ROWTYPE;g tycoon.opening_grant%ROWTYPE;f rpg.events%ROWTYPE;a rpg_ledger.transfers%ROWTYPE;b rpg_ledger.transfers%ROWTYPE;tr tycoon.treasury%ROWTYPE;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;SELECT principal INTO p FROM tycoon.authority;
 FOR c IN SELECT * FROM tycoon.control_change WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=c.id AND type='tycoon.control_change_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=c.tick;
  PERFORM rpg.require(c.revision=rev AND c.principal=p AND c.organization::text=f.data->>'organization' AND c.evidence=f.data AND c.fraction=tycoon.decimal(f.data->'ownership_fraction') AND c.prior_control=tycoon.control_at(c.organization,p,rev-1) AND c.controlled=tycoon.control_terms(f.data,p),'control history verification mismatch');
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.control WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.operating_segment WHERE operation_id=op),'separate control changes from monetary settlement and segment registration');
 END LOOP;
 FOR x IN SELECT * FROM tycoon.fx_settlement WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.id AND type='tycoon.fx_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=x.tick;
  SELECT * INTO STRICT a FROM rpg_ledger.transfers WHERE id=x.sell_transfer;SELECT * INTO STRICT b FROM rpg_ledger.transfers WHERE id=x.buy_transfer;
  PERFORM rpg.require(x.revision=rev AND x.principal=p AND x.evidence=f.data AND x.sell_account::text=f.data->>'sell_account' AND x.buy_account::text=f.data->>'buy_account' AND x.dealer_sell::text=f.data->>'dealer_sell' AND x.dealer_buy::text=f.data->>'dealer_buy' AND x.sell_amount=tycoon.decimal(f.data->'sell_amount') AND x.buy_amount=tycoon.fx_terms(f.data,p,rev) AND x.authority_snapshot->>'principal'=p::text AND x.authority_snapshot->>'actor'=f.data->>'actor','FX frozen basis mismatch');
  PERFORM rpg.require(a.id=tycoon.id_for(x.id,'fx-sell') AND b.id=tycoon.id_for(x.id,'fx-buy') AND a.operation_id=op AND b.operation_id=op AND a.revision=rev AND b.revision=rev AND a.tick=x.tick AND b.tick=x.tick AND a.debit=x.sell_account AND a.credit=x.dealer_sell AND b.debit=x.dealer_buy AND b.credit=x.buy_account AND a.amount=x.sell_amount AND b.amount=x.buy_amount AND a.denomination<>b.denomination,'FX two-leg receipt mismatch');
 END LOOP;
 FOR g IN SELECT * FROM tycoon.opening_grant WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=g.id AND type='tycoon.opening_cash_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=0;
  SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency='CR';SELECT * INTO STRICT a FROM rpg_ledger.transfers WHERE id=g.transfer_id;
  PERFORM rpg.require(g.revision=rev AND g.principal=p AND f.data->>'principal'=p::text AND req#>'{authorization,scopes}'?'tycoon.genesis' AND a.id=tycoon.id_for(g.id,'opening-cash') AND a.operation_id=op AND a.revision=rev AND a.tick=0 AND a.debit=tr.issuer AND a.credit=tr.beneficiary AND a.denomination='CR' AND a.amount=100000,'opening grant receipt mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.control_change WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.change_control') AND (SELECT count(*) FROM tycoon.fx_settlement WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.fx') AND (SELECT count(*) FROM tycoon.opening_grant WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.opening_cash'),'economic action coverage mismatch');
 RETURN jsonb_build_object('status','ok','control',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(xx) ORDER BY xx.id),'[]') FROM tycoon.control_change xx WHERE operation_id=op)),'fx',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(xx) ORDER BY xx.id),'[]') FROM tycoon.fx_settlement xx WHERE operation_id=op)),'opening',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(xx)),'[]') FROM tycoon.opening_grant xx WHERE operation_id=op)));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['control_change','fx_settlement','opening_grant'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES ('tycoon.change_control','tycoon','tycoon.change_control(jsonb,jsonb)'),('tycoon.recognize_currency','tycoon','tycoon.recognize_currency(jsonb,jsonb)'),('tycoon.fx','tycoon','tycoon.fx(jsonb,jsonb)'),('tycoon.opening_cash','tycoon','tycoon.opening_cash(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;

-- Compact trusted player-facing liquid report. No conversions, estimates, account IDs or private counterparty details.
CREATE FUNCTION tycoon.read_liquid(i uuid,rev bigint,epoch bigint,cfg text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;p uuid;totals jsonb;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT principal INTO STRICT p FROM tycoon.authority;
 WITH group_accounts AS (
  SELECT a.id,a.owner_id,a.denomination,tycoon.balance(a.id) AS cash,tycoon.reserved_balance(a.id) AS reserved
  FROM rpg_ledger.accounts a WHERE a.nonnegative AND tycoon.control_at(a.owner_id,p,rev)
 ), amount AS (
  SELECT denomination,coalesce(sum(cash) FILTER(WHERE owner_id=p),0) AS personal_cash,
   coalesce(sum(cash) FILTER(WHERE owner_id<>p),0) AS controlled_cash,coalesce(sum(reserved),0) AS reserved,
   coalesce(sum(reserved) FILTER(WHERE owner_id=p),0) AS personal_reserved,
   coalesce(sum(reserved) FILTER(WHERE owner_id<>p),0) AS controlled_reserved
  FROM group_accounts GROUP BY denomination
 )
 SELECT coalesce(jsonb_object_agg(a.denomination,jsonb_build_object('personal_cash',a.personal_cash::text,'corporate_cash',a.controlled_cash::text,
  'group_cash',(a.personal_cash+a.controlled_cash)::text,'personal_available',(a.personal_cash-a.personal_reserved)::text,
  'corporate_available',(a.controlled_cash-a.controlled_reserved)::text,'group_reserved',a.reserved::text,
  'rebate_obligation',tycoon.debt(a.denomination)::text)),'{}') INTO totals FROM amount a;
 RETURN jsonb_build_object('revision',f.revision::text,'tick',f.tick::text,'basis','liquid-only; separate denominations; corporate cash not personal net worth','currencies',totals);
END $$;
REVOKE ALL ON FUNCTION tycoon.read_liquid(uuid,bigint,bigint,text) FROM PUBLIC;
