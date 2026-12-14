-- Optional exact ledger; install after core, before initialize. No changes to core tables.
CREATE SCHEMA rpg_ledger;
REVOKE ALL ON SCHEMA rpg_ledger FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA rpg_ledger REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
CREATE TABLE rpg_ledger.accounts(
 id uuid PRIMARY KEY, owner_id uuid NOT NULL REFERENCES rpg.entities(id), denomination text NOT NULL,
 label text NOT NULL CHECK(length(btrim(label))>0), nonnegative boolean NOT NULL, revision bigint NOT NULL
);
CREATE TABLE rpg_ledger.transfers(
 id uuid PRIMARY KEY, operation_id uuid NOT NULL REFERENCES rpg.operations(id), denomination text NOT NULL,
 debit uuid NOT NULL REFERENCES rpg_ledger.accounts(id), credit uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 amount numeric NOT NULL CHECK(amount>0 AND amount<'Infinity'::numeric), CHECK(debit<>credit),
 tick bigint NOT NULL CHECK(tick>=0), revision bigint NOT NULL
);
CREATE INDEX transfers_debit ON rpg_ledger.transfers(debit);
CREATE INDEX transfers_credit ON rpg_ledger.transfers(credit);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON rpg_ledger.transfers FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
ALTER TABLE rpg_ledger.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE rpg_ledger.transfers ENABLE ROW LEVEL SECURITY;
CREATE VIEW rpg_ledger.balances WITH (security_invoker=true) AS
 SELECT a.*,coalesce((SELECT sum(t.amount) FROM rpg_ledger.transfers t WHERE t.credit=a.id),0)-coalesce((SELECT sum(t.amount) FROM rpg_ledger.transfers t WHERE t.debit=a.id),0) AS balance FROM rpg_ledger.accounts a;
CREATE FUNCTION rpg_ledger.validate(ctx jsonb,cfg jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.keys(cfg,ARRAY['denominations'],ARRAY['denominations']);
 PERFORM rpg.require(jsonb_typeof(cfg->'denominations')='object' AND cfg->'denominations'<>'{}'::jsonb,'denominations required');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_each(cfg->'denominations') x WHERE x.key !~ '^[a-zA-Z][a-zA-Z0-9_.-]{0,31}$' OR jsonb_typeof(x.value)<>'number' OR x.value#>>'{}' !~ '^([0-9]|1[0-8])$'),'invalid denomination precision');
 RETURN '{"status":"ok"}';
END $$;
CREATE FUNCTION rpg_ledger.create_account(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE;
BEGIN
 PERFORM rpg.keys(d,ARRAY['id','owner_id','denomination','label','nonnegative'],ARRAY['id','owner_id','denomination','label','nonnegative']);
 PERFORM rpg.require((ctx#>'{module_config,denominations}')?(d->>'denomination') AND jsonb_typeof(d->'nonnegative')='boolean','unknown denomination or account policy');
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.entities WHERE id=(d->>'owner_id')::uuid AND NOT archived),'invalid account owner');
 INSERT INTO rpg_ledger.accounts VALUES((d->>'id')::uuid,(d->>'owner_id')::uuid,d->>'denomination',d->>'label',(d->>'nonnegative')::boolean,(ctx->>'revision')::bigint) RETURNING * INTO a;
 RETURN jsonb_build_object('account',to_jsonb(a),'balance','0');
END $$;
CREATE FUNCTION rpg_ledger.transfer(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE; b rpg_ledger.accounts%ROWTYPE; t rpg_ledger.transfers%ROWTYPE; amount_value numeric; scale_limit integer; debit_balance numeric;
BEGIN
 PERFORM rpg.keys(d,ARRAY['id','debit','credit','amount'],ARRAY['id','debit','credit','amount']);
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(d->>'debit')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(d->>'credit')::uuid;
 PERFORM rpg.require(a.id<>b.id AND a.denomination=b.denomination,'invalid transfer accounts');
 scale_limit:=(ctx#>'{module_config,denominations}'->>a.denomination)::integer;
 PERFORM rpg.require(scale_limit IS NOT NULL AND jsonb_typeof(d->'amount')='string' AND d->>'amount'~'^(0|[1-9][0-9]*)(\.[0-9]+)?$' AND length(d->>'amount')<=100,'invalid exact amount');
 amount_value:=(d->>'amount')::numeric;
 PERFORM rpg.require(amount_value>0 AND scale(amount_value)<=scale_limit,'amount precision or sign invalid');
 SELECT balance INTO STRICT debit_balance FROM rpg_ledger.balances WHERE id=a.id;
 PERFORM rpg.require(NOT a.nonnegative OR debit_balance>=amount_value,'insufficient funds');
 INSERT INTO rpg_ledger.transfers VALUES((d->>'id')::uuid,(ctx->>'request_id')::uuid,a.denomination,a.id,b.id,amount_value,(ctx->>'tick')::bigint,(ctx->>'revision')::bigint) RETURNING * INTO t;
 RETURN jsonb_build_object('transfer',to_jsonb(t),'debit_balance',(debit_balance-amount_value)::text,'credit_balance',(SELECT balance::text FROM rpg_ledger.balances WHERE id=b.id));
END $$;
CREATE FUNCTION rpg_ledger.verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.balances WHERE nonnegative AND balance<0),'negative restricted balance');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.balances GROUP BY denomination HAVING sum(balance)<>0),'unbalanced denomination');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers t JOIN rpg_ledger.accounts a ON a.id=t.debit JOIN rpg_ledger.accounts b ON b.id=t.credit WHERE a.denomination<>t.denomination OR b.denomination<>t.denomination),'denomination mismatch');
 RETURN jsonb_build_object('status','ok','transfer_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY id),'[]') FROM rpg_ledger.transfers t WHERE operation_id=(args->>'request_id')::uuid)),
 'affected_balances',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'balance',balance::text) ORDER BY id),'[]') FROM rpg_ledger.balances WHERE revision=(ctx->>'revision')::bigint OR id IN (SELECT debit FROM rpg_ledger.transfers WHERE operation_id=(args->>'request_id')::uuid UNION SELECT credit FROM rpg_ledger.transfers WHERE operation_id=(args->>'request_id')::uuid)));
END $$;
INSERT INTO rpg.modules VALUES('ledger','0.1.0-dev','rpg_ledger.validate(jsonb,jsonb)','rpg_ledger.verify(jsonb,jsonb)');
INSERT INTO rpg.handlers VALUES('ledger.account','ledger','rpg_ledger.create_account(jsonb,jsonb)'),('ledger.transfer','ledger','rpg_ledger.transfer(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA rpg_ledger FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rpg_ledger FROM PUBLIC;
