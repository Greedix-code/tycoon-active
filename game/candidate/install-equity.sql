-- Phase 9G: direct principal equity, independent payment/sale and organization reward titles.
-- Nested equity and open-segment restructuring are intentionally not represented by this adapter.
CREATE TABLE tycoon.equity_step(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),organization uuid NOT NULL REFERENCES rpg.entities(id),
 principal uuid NOT NULL REFERENCES rpg.entities(id),operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 revision bigint NOT NULL,tick bigint NOT NULL,kind text NOT NULL CHECK(kind IN ('purchase','sale','reward')),
 before_fraction numeric NOT NULL CHECK(before_fraction BETWEEN 0 AND 1),fraction numeric NOT NULL CHECK(fraction BETWEEN 0 AND 1),
 controlled boolean NOT NULL,payment_id uuid UNIQUE REFERENCES tycoon.finance(id),sale_transfer uuid UNIQUE REFERENCES rpg_ledger.transfers(id),
 reward_delivery_id uuid UNIQUE REFERENCES tycoon.reward_delivery(id),evidence jsonb NOT NULL,
 CHECK((kind='purchase')=(payment_id IS NOT NULL)),CHECK((kind='sale')=(sale_transfer IS NOT NULL)),
 CHECK((kind='reward')=(reward_delivery_id IS NOT NULL)),UNIQUE(organization,revision)
);
CREATE INDEX equity_history ON tycoon.equity_step(organization,revision DESC);
CREATE INDEX equity_operation ON tycoon.equity_step(operation_id);
-- Initial evidence snapshot is immutable, not read from a mutable record on later revisions.
CREATE FUNCTION tycoon.ownership_at(owner uuid,p uuid,rev bigint) RETURNS TABLE(fraction numeric,controlled boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT q.fraction,q.controlled FROM (
  SELECT x.fraction,x.controlled,x.revision FROM tycoon.equity_step x WHERE x.organization=owner AND x.principal=p AND x.revision<=rev
  UNION ALL SELECT x.fraction,x.controlled,x.revision FROM tycoon.control_change x WHERE x.organization=owner AND x.principal=p AND x.revision<=rev
  UNION ALL SELECT c.fraction,true,coalesce(o.committed_revision,(o.request->>'expected_revision')::bigint+1) FROM tycoon.control c JOIN rpg.operations o ON o.id=c.operation_id JOIN tycoon.authority a ON a.principal=p WHERE c.owner_id=owner AND coalesce(o.committed_revision,(o.request->>'expected_revision')::bigint+1)<=rev
 ) q ORDER BY q.revision DESC LIMIT 1
$$;
CREATE OR REPLACE FUNCTION tycoon.control_at(owner uuid,p uuid,rev bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT owner=p OR coalesce((SELECT x.controlled FROM tycoon.ownership_at(owner,p,rev) x),false)
$$;
CREATE FUNCTION tycoon.fraction_at(owner uuid,p uuid,rev bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN owner=p THEN 1 ELSE coalesce((SELECT x.fraction FROM tycoon.ownership_at(owner,p,rev) x),0) END
$$;
CREATE FUNCTION tycoon.equity_open_guard(org uuid) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.operating_segment s JOIN rpg_ledger.accounts a ON a.id=s.company JOIN rpg_ledger.accounts b ON b.id=s.customer JOIN rpg_ledger.accounts c ON c.id=s.vendor WHERE org IN(a.owner_id,b.owner_id,c.owner_id) AND NOT EXISTS(SELECT 1 FROM tycoon.month_close m WHERE m.month_start=s.month_start) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=s.id)),'equity change requires prior affected operating obligations resolved');
END $$;
CREATE FUNCTION tycoon.equity_terms(v jsonb,p uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE org uuid;old_frac numeric;new_frac numeric;a rpg_ledger.accounts%ROWTYPE;b rpg_ledger.accounts%ROWTYPE;kind_value text:=v->>'kind';amount numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['organization','kind','fraction','debit','credit','amount','payment_id','actor','mandate','basis'],ARRAY['organization','kind','fraction','debit','credit','amount','payment_id','actor','mandate','basis']);
 PERFORM rpg.nonempty(v->>'basis');org:=(v->>'organization')::uuid;new_frac:=tycoon.decimal(v->'fraction');PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.subsidiary_edges(rev-1) z WHERE z.child=org),'nested holding requires corporate exchange');old_frac:=tycoon.fraction_at(org,p,rev-1);amount:=tycoon.decimal(v->'amount');
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'debit')::uuid;SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'credit')::uuid;
 PERFORM rpg.require(org<>p AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=org AND e.type='tycoon.organization' AND NOT archived) AND NOT EXISTS(SELECT 1 FROM tycoon.treasury tr JOIN rpg_ledger.accounts z ON z.id=tr.issuer WHERE z.owner_id=org) AND new_frac<=1 AND amount>0 AND a.nonnegative AND b.nonnegative AND a.denomination=b.denomination AND a.owner_id<>b.owner_id AND org NOT IN(a.owner_id,b.owner_id) AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=a.denomination) AND NOT EXISTS(SELECT 1 FROM tycoon.treasury tr WHERE tr.issuer IN(a.id,b.id)),'invalid direct independent equity transaction');
 IF kind_value='purchase' THEN
  PERFORM rpg.require(a.owner_id=p AND NOT tycoon.control_at(b.owner_id,p,rev-1) AND new_frac>old_frac AND nullif(v->>'payment_id','') IS NOT NULL,'actual independent equity purchase required');
 ELSIF kind_value='sale' THEN
  PERFORM rpg.require(b.owner_id=p AND NOT tycoon.control_at(a.owner_id,p,rev-1) AND new_frac<old_frac AND v->>'payment_id'='','actual equity disposal required');
 ELSE RAISE EXCEPTION 'invalid equity transaction' USING ERRCODE='22023';END IF;
 -- This slice uses majority control; separately negotiated governance remains an explicit later amendment.
 PERFORM rpg.require(tycoon.control_at(org,p,rev-1)=(old_frac>0.5),'non-majority governance requires reviewed separate restructuring');
 RETURN jsonb_build_object('before',old_frac::text,'after',new_frac::text,'controlled',new_frac>0.5);
END $$;
CREATE FUNCTION tycoon.exchange_equity(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;v jsonb;p uuid;org uuid;terms jsonb;pay tycoon.finance%ROWTYPE;pay_id uuid;tid uuid;
 op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');mid uuid;amount numeric;a uuid;b uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.exchange_equity');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.equity_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;org:=(v->>'organization')::uuid;terms:=tycoon.equity_terms(v,p,rev);PERFORM tycoon.equity_open_guard(org);
 a:=(v->>'debit')::uuid;b:=(v->>'credit')::uuid;mid:=nullif(v->>'mandate','')::uuid;amount:=tycoon.decimal(v->'amount');
 IF v->>'kind'='purchase' THEN
  pay_id:=(v->>'payment_id')::uuid;SELECT * INTO STRICT pay FROM tycoon.finance WHERE id=pay_id AND operation_id=op AND kind='payment';
  PERFORM rpg.require(pay.eligible AND pay.debit=a AND pay.credit=b AND pay.amount=amount AND pay.actor::text=v->>'actor' AND pay.mandate_id IS NOT DISTINCT FROM mid AND (SELECT tick FROM rpg_ledger.transfers WHERE id=pay.external_id)=t AND NOT EXISTS(SELECT 1 FROM tycoon.title_step WHERE payment_id=pay_id),'equity purchase must match distinct actual payment');
 ELSE
  PERFORM tycoon.mandate_snapshot(ctx,p,(v->>'actor')::uuid,b,'tycoon.exchange_equity',mid);
  PERFORM rpg.require(tycoon.balance(a)>=amount,'unfunded independent equity buyer');
  tid:=tycoon.transfer(ctx,f.id,'equity-sale',a,b,amount);
 END IF;
 INSERT INTO tycoon.equity_step VALUES(f.id,org,p,op,rev,t,v->>'kind',(terms->>'before')::numeric,(terms->>'after')::numeric,(terms->>'controlled')::boolean,pay_id,tid,NULL,v);
 RETURN jsonb_build_object('status','settled','organization',org,'fraction',terms->>'after','controlled',terms->'controlled');
END $$;
CREATE FUNCTION tycoon.equity_reward(ctx jsonb,delivery_ref uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE d tycoon.reward_delivery%ROWTYPE;org uuid;rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=delivery_ref AND operation_id=op;
 IF d.actual_snapshot->>'type'<>'tycoon.asset_title' THEN RETURN;END IF;
 org:=(d.actual_snapshot#>>'{data,asset_id}')::uuid;
 IF NOT EXISTS(SELECT 1 FROM rpg.entities WHERE id=org AND type='tycoon.organization') THEN RETURN;END IF;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.subsidiary_edges(rev-1) z WHERE z.child=org) AND tycoon.fraction_at(org,d.principal,rev-1)=0 AND NOT tycoon.control_at(org,d.principal,rev-1) AND d.actual_snapshot#>'{data,control}'='true'::jsonb AND tycoon.decimal(d.actual_snapshot#>'{data,ownership_fraction}')=1 AND (d.actual_snapshot->>'revision')::bigint=rev AND NOT EXISTS(SELECT 1 FROM tycoon.treasury tr JOIN rpg_ledger.accounts a ON a.id=tr.issuer WHERE a.owner_id=org),'actual newly acquired full organization reward required');
 PERFORM tycoon.equity_open_guard(org);
 INSERT INTO tycoon.equity_step VALUES(d.fact_id,org,d.principal,op,rev,d.tick,'reward',0,1,true,NULL,NULL,d.id,d.actual_snapshot);
END $$;
CREATE FUNCTION tycoon.equity_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.equity_step WHERE operation_id=op AND sale_transfer=tid)
$$;
CREATE FUNCTION tycoon.equity_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;
 x tycoon.equity_step%ROWTYPE;f rpg.events%ROWTYPE;d tycoon.reward_delivery%ROWTYPE;pay tycoon.finance%ROWTYPE;tr rpg_ledger.transfers%ROWTYPE;v jsonb;terms jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR x IN SELECT * FROM tycoon.equity_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.id AND visibility='private' AND tick=x.tick AND revision<=rev;
  PERFORM rpg.require(x.revision=rev AND x.principal=p AND x.before_fraction=tycoon.fraction_at(x.organization,p,rev-1) AND NOT EXISTS(SELECT 1 FROM tycoon.control_change WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.control WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.operating_segment WHERE operation_id=op),'equity history/operation separation mismatch');
  IF x.kind='reward' THEN
   SELECT * INTO STRICT d FROM tycoon.reward_delivery WHERE id=x.reward_delivery_id AND operation_id=op;
   PERFORM rpg.require(f.type='tycoon.delivery_fact' AND d.fact_id=x.id AND d.principal=p AND d.actual_snapshot=x.evidence AND d.actual_snapshot#>>'{data,asset_id}'=x.organization::text AND x.before_fraction=0 AND x.fraction=1 AND x.controlled AND d.actual_snapshot#>'{data,control}'='true'::jsonb AND tycoon.decimal(d.actual_snapshot#>'{data,ownership_fraction}')=1,'organization reward equity mismatch');
   PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers WHERE operation_id=op),'organization reward separate from cash transfers');
  ELSE
   v:=f.data;terms:=tycoon.equity_terms(v,p,rev);
   PERFORM rpg.require(f.type='tycoon.equity_fact' AND f.operation_id=op AND f.revision=rev AND x.evidence=v AND x.organization::text=v->>'organization' AND x.kind=v->>'kind' AND x.fraction=(terms->>'after')::numeric AND x.controlled=(terms->>'controlled')::boolean,'equity terms mismatch');
   IF x.kind='purchase' THEN
    SELECT * INTO STRICT pay FROM tycoon.finance WHERE id=x.payment_id AND operation_id=op AND kind='payment';
    PERFORM rpg.require(pay.id::text=v->>'payment_id' AND pay.eligible AND pay.debit::text=v->>'debit' AND pay.credit::text=v->>'credit' AND pay.amount=tycoon.decimal(v->'amount') AND pay.actor::text=v->>'actor' AND pay.mandate_id IS NOT DISTINCT FROM nullif(v->>'mandate','')::uuid AND (SELECT tick FROM rpg_ledger.transfers WHERE id=pay.external_id)=x.tick AND NOT EXISTS(SELECT 1 FROM tycoon.title_step WHERE payment_id=pay.id) AND NOT EXISTS(SELECT 1 FROM tycoon.finance WHERE original_id=pay.id AND operation_id=op),'equity purchase mismatch');
    PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers z WHERE z.operation_id=op AND z.id IS DISTINCT FROM pay.external_id AND z.id IS DISTINCT FROM pay.system_id),'equity purchase operation contains unrelated transfers');
   ELSE
    SELECT * INTO STRICT tr FROM rpg_ledger.transfers WHERE id=x.sale_transfer;
    PERFORM rpg.require(tr.id=tycoon.id_for(x.id,'equity-sale') AND tr.operation_id=op AND tr.revision=rev AND tr.tick=x.tick AND tr.debit::text=v->>'debit' AND tr.credit::text=v->>'credit' AND tr.amount=tycoon.decimal(v->'amount') AND NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers z WHERE z.operation_id=op AND z.id<>tr.id),'equity sale receipt mismatch');
   END IF;
  END IF;
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.reward_delivery rd JOIN rpg.entities e ON e.id::text=rd.actual_snapshot#>>'{data,asset_id}' WHERE rd.operation_id=op AND rd.actual_snapshot->>'type'='tycoon.asset_title' AND e.type='tycoon.organization' AND NOT EXISTS(SELECT 1 FROM tycoon.equity_step es WHERE es.reward_delivery_id=rd.id AND es.operation_id=op)),'missing organization reward equity');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.equity_step WHERE operation_id=op AND kind<>'reward')=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.exchange_equity'),'equity action coverage mismatch');
 RETURN jsonb_build_object('status','ok','equity',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(es) ORDER BY es.id),'[]') FROM tycoon.equity_step es WHERE es.operation_id=op)));
END $$;
ALTER TABLE tycoon.equity_step ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.equity_step FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.exchange_equity','tycoon','tycoon.exchange_equity(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;

-- T-21: an acyclic single-parent ownership forest, with actual corporate acquisition/disposal.
CREATE TABLE tycoon.subsidiary_step(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),parent uuid NOT NULL REFERENCES rpg.entities(id),child uuid NOT NULL REFERENCES rpg.entities(id),
 principal uuid NOT NULL REFERENCES rpg.entities(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 kind text NOT NULL CHECK(kind IN('purchase','sale')),before_fraction numeric NOT NULL CHECK(before_fraction BETWEEN 0 AND 1),fraction numeric NOT NULL CHECK(fraction BETWEEN 0 AND 1),
 payment_id uuid UNIQUE REFERENCES tycoon.finance(id),sale_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),evidence jsonb NOT NULL,
 CHECK(parent<>child),CHECK((kind='purchase')=(payment_id IS NOT NULL)),CHECK((kind='sale')=(sale_id IS NOT NULL)),UNIQUE(child,revision)
);
CREATE INDEX subsidiary_history ON tycoon.subsidiary_step(child,revision DESC);
CREATE INDEX subsidiary_parent ON tycoon.subsidiary_step(parent,revision DESC);
CREATE FUNCTION tycoon.subsidiary_edges(rev bigint) RETURNS TABLE(parent uuid,child uuid,fraction numeric) LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT x.parent,x.child,x.fraction FROM (SELECT DISTINCT ON(s.child) s.parent,s.child,s.fraction FROM tycoon.subsidiary_step s WHERE s.revision<=rev ORDER BY s.child,s.revision DESC) x WHERE x.fraction>0
$$;
CREATE FUNCTION tycoon.ownership_forest(p uuid,rev bigint) RETURNS TABLE(org uuid,parent uuid,share numeric,controlled boolean,depth integer,edge_fraction numeric) LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH RECURSIVE edges AS MATERIALIZED(SELECT * FROM tycoon.subsidiary_edges(rev)),tree(org,parent,share,controlled,depth,edge_fraction) AS (
 SELECT e.id,p,o.fraction,o.controlled,0,o.fraction FROM rpg.entities e CROSS JOIN LATERAL tycoon.ownership_at(e.id,p,rev) o WHERE e.type='tycoon.organization' AND o.fraction>0
 UNION ALL SELECT x.child,x.parent,t.share*x.fraction,t.controlled AND x.fraction>0.5,t.depth+1,x.fraction FROM tree t JOIN edges x ON x.parent=t.org
 ) SELECT * FROM tree
$$;
CREATE OR REPLACE FUNCTION tycoon.control_at(owner uuid,p uuid,rev bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH RECURSIVE chain(org,controlled) AS (
 SELECT owner,true UNION ALL SELECT e.parent,c.controlled AND e.fraction>0.5 FROM chain c JOIN LATERAL (SELECT x.parent,x.fraction FROM tycoon.subsidiary_step x WHERE x.child=c.org AND x.revision<=rev ORDER BY x.revision DESC LIMIT 1) e ON e.fraction>0
 )
 SELECT owner=p OR EXISTS(SELECT 1 FROM chain c CROSS JOIN LATERAL tycoon.ownership_at(c.org,p,rev) o WHERE c.controlled AND o.controlled)
$$;
CREATE OR REPLACE FUNCTION tycoon.fraction_at(owner uuid,p uuid,rev bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH RECURSIVE chain(org,share) AS (
 SELECT owner,1::numeric UNION ALL SELECT e.parent,c.share*e.fraction FROM chain c JOIN LATERAL (SELECT x.parent,x.fraction FROM tycoon.subsidiary_step x WHERE x.child=c.org AND x.revision<=rev ORDER BY x.revision DESC LIMIT 1) e ON e.fraction>0
 )
 SELECT CASE WHEN owner=p THEN 1 ELSE coalesce((SELECT sum(c.share*o.fraction) FROM chain c CROSS JOIN LATERAL tycoon.ownership_at(c.org,p,rev) o),0) END
$$;
CREATE FUNCTION tycoon.subtree(org uuid,rev bigint) RETURNS TABLE(id uuid) LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 WITH RECURSIVE x(id) AS (SELECT org UNION SELECT e.child FROM x JOIN tycoon.subsidiary_edges(rev) e ON e.parent=x.id) SELECT id FROM x
$$;
CREATE OR REPLACE FUNCTION tycoon.equity_open_guard(org uuid) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.operating_segment s JOIN rpg_ledger.accounts a ON a.id=s.company JOIN rpg_ledger.accounts b ON b.id=s.customer JOIN rpg_ledger.accounts c ON c.id=s.vendor WHERE EXISTS(SELECT 1 FROM tycoon.subtree(org,9223372036854775807) x WHERE x.id IN(a.owner_id,b.owner_id,c.owner_id)) AND NOT EXISTS(SELECT 1 FROM tycoon.month_close m WHERE m.month_start=s.month_start) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=s.id)),'ownership change requires affected subtree operating obligations resolved');
END $$;
CREATE FUNCTION tycoon.subsidiary_terms(v jsonb,p uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE par uuid:=(v->>'parent')::uuid;ch uuid:=(v->>'child')::uuid;edge record;old_fraction numeric:=0;new_fraction numeric:=tycoon.decimal(v->'fraction');a rpg_ledger.accounts%ROWTYPE;b rpg_ledger.accounts%ROWTYPE;kind_value text:=v->>'kind';
BEGIN
 PERFORM rpg.keys(v,ARRAY['parent','child','kind','fraction','debit','credit','amount','payment_id','actor','mandate','basis'],ARRAY['parent','child','kind','fraction','debit','credit','amount','payment_id','actor','mandate','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require(par<>ch AND par<>p AND ch<>p AND tycoon.control_at(par,p,rev-1) AND new_fraction<=1 AND tycoon.decimal(v->'amount')>0 AND (SELECT count(*) FROM rpg.entities WHERE id IN(par,ch) AND type='tycoon.organization' AND NOT archived)=2 AND NOT EXISTS(SELECT 1 FROM tycoon.treasury tr JOIN rpg_ledger.accounts z ON z.id=tr.issuer WHERE z.owner_id IN(par,ch)),'actual controlled corporate parent and independent organization required');
 SELECT * INTO edge FROM tycoon.subsidiary_edges(rev-1) x WHERE x.child=ch;
 IF FOUND THEN PERFORM rpg.require(edge.parent=par,'single actual corporate holder required');old_fraction:=edge.fraction;END IF;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.ownership_at(ch,p,rev-1) o WHERE o.fraction>0) AND NOT EXISTS(SELECT 1 FROM tycoon.subtree(ch,rev-1) x WHERE x.id=par),'no direct overlap or circular holding');
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'debit')::uuid;SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'credit')::uuid;
 PERFORM rpg.require(a.nonnegative AND b.nonnegative AND a.denomination=b.denomination AND a.owner_id<>b.owner_id AND ch NOT IN(a.owner_id,b.owner_id) AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=a.denomination),'actual independent funded consideration required');
 IF kind_value='purchase' THEN
  PERFORM rpg.require(a.owner_id=par AND NOT tycoon.control_at(b.owner_id,p,rev-1) AND new_fraction>old_fraction AND v->>'payment_id'<>'','actual external subsidiary purchase required');
 ELSIF kind_value='sale' THEN
  PERFORM rpg.require(b.owner_id=par AND NOT tycoon.control_at(a.owner_id,p,rev-1) AND new_fraction<old_fraction AND v->>'payment_id'='','actual external subsidiary sale required');
 ELSE RAISE EXCEPTION 'unsupported subsidiary transaction' USING ERRCODE='22023';END IF;
 RETURN jsonb_build_object('before',old_fraction::text,'after',new_fraction::text);
END $$;
CREATE FUNCTION tycoon.exchange_subsidiary(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;v jsonb;q jsonb;pay tycoon.finance%ROWTYPE;pay_id uuid;tid uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');a uuid;b uuid;mid uuid;amount numeric;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.exchange_subsidiary');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.subsidiary_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.subsidiary_terms(v,p,rev);PERFORM tycoon.equity_open_guard((v->>'child')::uuid);a:=(v->>'debit')::uuid;b:=(v->>'credit')::uuid;mid:=nullif(v->>'mandate','')::uuid;amount:=tycoon.decimal(v->'amount');
 IF v->>'kind'='purchase' THEN
  pay_id:=(v->>'payment_id')::uuid;SELECT * INTO STRICT pay FROM tycoon.finance WHERE id=pay_id AND operation_id=op AND kind='payment';
  PERFORM rpg.require(pay.eligible AND pay.debit=a AND pay.credit=b AND pay.amount=amount AND pay.actor::text=v->>'actor' AND pay.mandate_id IS NOT DISTINCT FROM mid AND (SELECT tick FROM rpg_ledger.transfers WHERE id=pay.external_id)=t,'actual matched subsidiary payment required');
 ELSE
  PERFORM tycoon.mandate_snapshot(ctx,p,(v->>'actor')::uuid,b,'tycoon.exchange_subsidiary',mid);
  PERFORM rpg.require(tycoon.balance(a)>=amount,'unfunded subsidiary buyer');
  tid:=tycoon.transfer(ctx,f.id,'subsidiary-sale',a,b,amount);
 END IF;
 INSERT INTO tycoon.subsidiary_step VALUES(f.id,(v->>'parent')::uuid,(v->>'child')::uuid,p,op,rev,t,v->>'kind',(q->>'before')::numeric,(q->>'after')::numeric,pay_id,tid,v);
 RETURN jsonb_build_object('status','settled','organization',v->>'child','fraction',q->>'after');
END $$;
CREATE FUNCTION tycoon.subsidiary_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.subsidiary_step WHERE operation_id=op AND sale_id=tid)
$$;
CREATE FUNCTION tycoon.subsidiary_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;x tycoon.subsidiary_step%ROWTYPE;f rpg.events%ROWTYPE;v jsonb;q jsonb;pay tycoon.finance%ROWTYPE;tr rpg_ledger.transfers%ROWTYPE;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR x IN SELECT * FROM tycoon.subsidiary_step WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.id AND type='tycoon.subsidiary_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=x.tick;
  v:=f.data;q:=tycoon.subsidiary_terms(v,p,rev);
  PERFORM rpg.require(x.revision=rev AND x.principal=p AND x.parent::text=v->>'parent' AND x.child::text=v->>'child' AND x.kind=v->>'kind' AND x.before_fraction=(q->>'before')::numeric AND x.fraction=(q->>'after')::numeric AND x.evidence=v AND NOT EXISTS(SELECT 1 FROM tycoon.equity_step WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.control_change WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.control WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.title_step WHERE operation_id=op) AND NOT EXISTS(SELECT 1 FROM tycoon.operating_segment WHERE operation_id=op),'subsidiary history or operation separation mismatch');
  IF x.kind='purchase' THEN
   SELECT * INTO STRICT pay FROM tycoon.finance WHERE id=x.payment_id AND operation_id=op AND kind='payment';
   PERFORM rpg.require(pay.id::text=v->>'payment_id' AND pay.eligible AND pay.debit::text=v->>'debit' AND pay.credit::text=v->>'credit' AND pay.amount=tycoon.decimal(v->'amount') AND pay.actor::text=v->>'actor' AND pay.mandate_id IS NOT DISTINCT FROM nullif(v->>'mandate','')::uuid AND (SELECT tick FROM rpg_ledger.transfers WHERE id=pay.external_id)=x.tick AND NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers z WHERE z.operation_id=op AND z.id IS DISTINCT FROM pay.external_id AND z.id IS DISTINCT FROM pay.system_id),'exact separate subsidiary purchase mismatch');
  ELSE
   SELECT * INTO STRICT tr FROM rpg_ledger.transfers WHERE id=x.sale_id;
   PERFORM rpg.require(tr.id=tycoon.id_for(x.id,'subsidiary-sale') AND tr.operation_id=op AND tr.revision=rev AND tr.tick=x.tick AND tr.debit::text=v->>'debit' AND tr.credit::text=v->>'credit' AND tr.amount=tycoon.decimal(v->'amount') AND NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers z WHERE z.operation_id=op AND z.id<>tr.id),'exact subsidiary disposal mismatch');
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.subsidiary_step WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') z WHERE z->>'action'='tycoon.exchange_subsidiary'),'subsidiary action coverage');
 RETURN jsonb_build_object('status','ok','subsidiaries',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.id),'[]') FROM tycoon.subsidiary_step z WHERE z.operation_id=op)));
END $$;
ALTER TABLE tycoon.subsidiary_step ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.subsidiary_step FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES('tycoon.exchange_subsidiary','tycoon','tycoon.exchange_subsidiary(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
