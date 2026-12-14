-- Whole ordinary asset title custody. Equity/governance transactions require a later dedicated adapter.
CREATE TABLE tycoon.title_step(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),asset_id uuid NOT NULL REFERENCES rpg.entities(id),prior_step uuid UNIQUE REFERENCES tycoon.title_step(id),
 from_owner uuid REFERENCES rpg.entities(id),to_owner uuid NOT NULL REFERENCES rpg.entities(id),title_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),
 kind text NOT NULL CHECK(kind IN ('purchase','sale','reward','barter')),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 payment_id uuid UNIQUE REFERENCES tycoon.finance(id),sale_transfer uuid UNIQUE REFERENCES rpg_ledger.transfers(id),reward_delivery_id uuid UNIQUE REFERENCES tycoon.reward_delivery(id),
 snapshot jsonb NOT NULL,evidence jsonb NOT NULL,
 CHECK((kind='purchase')=(payment_id IS NOT NULL)),CHECK((kind='sale')=(sale_transfer IS NOT NULL)),CHECK((kind='reward')=(reward_delivery_id IS NOT NULL)),
 CHECK((kind='reward')=(from_owner IS NULL)),UNIQUE(asset_id,revision)
);
CREATE UNIQUE INDEX title_initial ON tycoon.title_step(asset_id) WHERE prior_step IS NULL;
CREATE INDEX title_history ON tycoon.title_step(asset_id,revision DESC);
CREATE INDEX title_op ON tycoon.title_step(operation_id);
CREATE FUNCTION tycoon.title_at(asset_ref uuid,rev bigint) RETURNS tycoon.title_step LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT s FROM tycoon.title_step s WHERE asset_id=asset_ref AND revision<=rev ORDER BY revision DESC LIMIT 1
$$;
CREATE FUNCTION tycoon.title_record(title_ref uuid,asset_ref uuid,holder uuid,denomination_value text) RETURNS rpg.records LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE rr rpg.records%ROWTYPE;
BEGIN
 SELECT * INTO STRICT rr FROM rpg.records WHERE id=title_ref AND type='tycoon.asset_title' AND NOT archived;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=asset_ref AND e.type='tycoon.asset' AND NOT archived) AND rr.entity_id=holder AND rr.data->>'asset_id'=asset_ref::text AND tycoon.decimal(rr.data->'ownership_fraction')=1 AND rr.data->'control'='true'::jsonb AND rr.data->>'denomination'=denomination_value AND rr.data->>'description'<>'','actual whole ordinary asset title required');
 RETURN rr;
END $$;
CREATE FUNCTION tycoon.title_reward(ctx jsonb,delivery_ref uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE;rr rpg.records%ROWTYPE;asset_ref uuid;rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery_ref AND operation_id=op;
 IF d.actual_snapshot->>'type'<>'tycoon.asset_title' THEN RETURN; END IF;
 asset_ref:=(d.actual_snapshot#>>'{data,asset_id}')::uuid;
 IF NOT EXISTS(SELECT 1 FROM rpg.entities WHERE id=asset_ref AND type='tycoon.asset') THEN RETURN; END IF;
 rr:=tycoon.title_record(d.actual_record,asset_ref,d.principal,d.actual_snapshot#>>'{data,denomination}');
 PERFORM rpg.require(rr.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.title_step WHERE asset_id=asset_ref),'reward title already owned or not newly delivered');
 INSERT INTO tycoon.title_step VALUES(d.fact_id,asset_ref,NULL,NULL,d.principal,rr.id,'reward',op,rev,d.tick,NULL,NULL,d.id,to_jsonb(rr),d.actual_snapshot);
END $$;
CREATE FUNCTION tycoon.title_terms(v jsonb,p uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE;b rpg_ledger.accounts%ROWTYPE;rr rpg.records%ROWTYPE;old_title tycoon.title_step%ROWTYPE;asset_ref uuid;prior_ref uuid;amount numeric;kind_value text:=v->>'kind';
BEGIN
 PERFORM rpg.keys(v,ARRAY['kind','asset_id','prior_step','from_owner','to_owner','title_id','debit','credit','amount','payment_id','actor','mandate','basis'],ARRAY['kind','asset_id','prior_step','from_owner','to_owner','title_id','debit','credit','amount','payment_id','actor','mandate','basis']);
 PERFORM rpg.nonempty(v->>'basis');asset_ref:=(v->>'asset_id')::uuid;prior_ref:=nullif(v->>'prior_step','')::uuid;amount:=tycoon.decimal(v->'amount');
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'debit')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'credit')::uuid;
 PERFORM rpg.require(kind_value IN ('purchase','sale') AND a.nonnegative AND b.nonnegative AND a.owner_id<>b.owner_id AND a.denomination=b.denomination AND a.owner_id::text=v->>'to_owner' AND b.owner_id::text=v->>'from_owner' AND amount>0 AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=a.denomination) AND NOT EXISTS(SELECT 1 FROM tycoon.treasury tr WHERE tr.issuer IN(a.id,b.id)),'actual independent paid title exchange required');
 old_title:=tycoon.title_at(asset_ref,rev-1);
 PERFORM rpg.require(prior_ref IS NOT DISTINCT FROM old_title.id AND (old_title.id IS NULL OR old_title.to_owner=b.owner_id),'title chain or current seller mismatch');
 IF kind_value='purchase' THEN
  PERFORM rpg.require(tycoon.control_at(a.owner_id,p,rev) AND NOT tycoon.control_at(b.owner_id,p,rev) AND nullif(v->>'payment_id','') IS NOT NULL,'purchase must be actual external acquisition');
 ELSE
  PERFORM rpg.require(old_title.id IS NOT NULL AND tycoon.control_at(b.owner_id,p,rev) AND NOT tycoon.control_at(a.owner_id,p,rev) AND v->>'payment_id'='','sale must transfer actual current group title');
 END IF;
 rr:=tycoon.title_record((v->>'title_id')::uuid,asset_ref,a.owner_id,a.denomination);
 PERFORM rpg.require(rr.revision=rev,'new owner title must be recorded atomically');
 RETURN to_jsonb(rr);
END $$;
CREATE FUNCTION tycoon.exchange_title(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;v jsonb;p uuid;rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;t bigint:=rpg.uint(ctx->'tick');snapshot jsonb;payment_ref uuid;transfer_ref uuid;payment tycoon.finance%ROWTYPE;amount numeric;a uuid;b uuid;mid uuid;kind_value text;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.exchange_title');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.title_exchange_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;snapshot:=tycoon.title_terms(v,p,rev);amount:=tycoon.decimal(v->'amount');a:=(v->>'debit')::uuid;b:=(v->>'credit')::uuid;mid:=nullif(v->>'mandate','')::uuid;kind_value:=v->>'kind';
 IF kind_value='purchase' THEN
  payment_ref:=(v->>'payment_id')::uuid;SELECT * INTO STRICT payment FROM tycoon.finance WHERE id=payment_ref AND operation_id=op AND kind='payment';
  PERFORM rpg.require(payment.eligible AND payment.debit=a AND payment.credit=b AND payment.amount=amount AND payment.actor::text=v->>'actor' AND payment.mandate_id IS NOT DISTINCT FROM mid AND (SELECT tick FROM rpg_ledger.transfers WHERE id=payment.external_id)=t AND NOT EXISTS(SELECT 1 FROM tycoon.finance WHERE original_id=payment.id AND operation_id=op),'title purchase requires matching actual settled consideration');
 ELSE
  PERFORM tycoon.mandate_snapshot(ctx,p,(v->>'actor')::uuid,b,'tycoon.exchange_title',mid);
  PERFORM rpg.require(tycoon.balance(a)>=amount,'unfunded sale proceeds');
  transfer_ref:=tycoon.transfer(ctx,f.id,'title-sale',a,b,amount);
 END IF;
 INSERT INTO tycoon.title_step VALUES(f.id,(v->>'asset_id')::uuid,nullif(v->>'prior_step','')::uuid,(v->>'from_owner')::uuid,(v->>'to_owner')::uuid,(v->>'title_id')::uuid,kind_value,op,rev,t,payment_ref,transfer_ref,NULL,snapshot,v);
 RETURN jsonb_build_object('status','settled','asset_id',v->>'asset_id','title_id',v->>'title_id','kind',kind_value);
END $$;
CREATE FUNCTION tycoon.title_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.title_step WHERE operation_id=op AND sale_transfer=tid)
$$;
CREATE FUNCTION tycoon.title_visible(title_ref uuid,asset_text text,rev bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.title_step s JOIN tycoon.authority a ON tycoon.control_at(s.to_owner,a.principal,rev)
 WHERE s.title_id=title_ref AND s.asset_id::text=asset_text AND s.revision<=rev AND NOT EXISTS(SELECT 1 FROM tycoon.title_step z WHERE z.asset_id=s.asset_id AND z.revision<=rev AND z.revision>s.revision))
 OR EXISTS(SELECT 1 FROM tycoon.equity_step es JOIN tycoon.reward_delivery d ON d.id=es.reward_delivery_id JOIN tycoon.authority a ON a.principal=es.principal WHERE d.actual_record=title_ref AND es.organization::text=asset_text AND es.revision<=rev AND NOT EXISTS(SELECT 1 FROM tycoon.equity_step newer WHERE newer.organization=es.organization AND newer.revision>es.revision AND newer.revision<=rev))
$$;
CREATE FUNCTION tycoon.title_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;s tycoon.title_step%ROWTYPE;f rpg.events%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;payment tycoon.finance%ROWTYPE;tr rpg_ledger.transfers%ROWTYPE;v jsonb;expected jsonb;rr rpg.records%ROWTYPE;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR s IN SELECT * FROM tycoon.title_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=s.id AND visibility='private' AND tick=s.tick AND revision<=rev;
  IF s.kind='barter' THEN
   -- Both title legs are recomputed and checked by barter_verify.
   PERFORM rpg.require(s.revision=rev AND f.operation_id=op AND f.revision=rev AND f.type IN('tycoon.barter_fact','tycoon.barter_leg'),'barter title source mismatch');
   CONTINUE;
  ELSIF s.kind='reward' THEN
   SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=s.reward_delivery_id AND operation_id=op;
   rr:=tycoon.title_record(d.actual_record,s.asset_id,d.principal,d.actual_snapshot#>>'{data,denomination}');
   PERFORM rpg.require(f.type='tycoon.delivery_fact' AND d.fact_id=s.id AND s.prior_step IS NULL AND s.from_owner IS NULL AND s.title_id=d.actual_record AND s.to_owner=d.principal AND s.tick=d.tick AND s.evidence=d.actual_snapshot AND s.snapshot=to_jsonb(rr),'actual reward title mismatch');
  ELSE
   v:=f.data;expected:=tycoon.title_terms(v,p,rev);
   PERFORM rpg.require(f.type='tycoon.title_exchange_fact' AND f.operation_id=op AND f.revision=rev AND s.evidence=v AND s.snapshot=expected AND s.asset_id::text=v->>'asset_id' AND s.prior_step IS NOT DISTINCT FROM nullif(v->>'prior_step','')::uuid AND s.from_owner::text=v->>'from_owner' AND s.to_owner::text=v->>'to_owner' AND s.title_id::text=v->>'title_id' AND s.kind=v->>'kind','title exchange source mismatch');
   IF s.kind='purchase' THEN
    SELECT * INTO STRICT payment FROM tycoon.finance WHERE id=s.payment_id AND operation_id=op AND kind='payment';
    PERFORM rpg.require(payment.id::text=v->>'payment_id' AND payment.eligible AND payment.debit::text=v->>'debit' AND payment.credit::text=v->>'credit' AND payment.amount=tycoon.decimal(v->'amount') AND payment.actor::text=v->>'actor' AND payment.mandate_id IS NOT DISTINCT FROM nullif(v->>'mandate','')::uuid AND (SELECT tick FROM rpg_ledger.transfers WHERE id=payment.external_id)=s.tick,'purchase receipt mismatch');
   ELSE
    SELECT * INTO STRICT tr FROM rpg_ledger.transfers WHERE id=s.sale_transfer;
    PERFORM rpg.require(tr.id=tycoon.id_for(s.id,'title-sale') AND tr.operation_id=op AND tr.revision=rev AND tr.tick=s.tick AND tr.debit::text=v->>'debit' AND tr.credit::text=v->>'credit' AND tr.amount=tycoon.decimal(v->'amount'),'sale receipt mismatch');
   END IF;
  END IF;
  PERFORM rpg.require(s.revision=rev,'title revision mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd JOIN rpg.entities e ON e.id=(rd.actual_snapshot#>>'{data,asset_id}')::uuid WHERE rd.operation_id=op AND rd.actual_snapshot->>'type'='tycoon.asset_title' AND e.type='tycoon.asset' AND NOT EXISTS(SELECT 1 FROM tycoon.title_step ts WHERE ts.reward_delivery_id=rd.id AND ts.operation_id=op)),'unregistered reward title');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records r JOIN rpg.entities e ON e.id::text=r.data->>'asset_id' WHERE r.type='tycoon.asset_title' AND e.type='tycoon.asset' AND r.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.title_step ts WHERE ts.title_id=r.id AND ts.operation_id=op AND ts.snapshot=to_jsonb(r))),'unverified ordinary title record mutation');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.title_step WHERE operation_id=op AND kind IN ('purchase','sale'))=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.exchange_title'),'title action coverage mismatch');
 RETURN jsonb_build_object('status','ok','titles',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(ts) ORDER BY ts.id),'[]') FROM tycoon.title_step ts WHERE operation_id=op)));
END $$;
ALTER TABLE tycoon.title_step ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.title_step FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.exchange_title','tycoon','tycoon.exchange_title(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
