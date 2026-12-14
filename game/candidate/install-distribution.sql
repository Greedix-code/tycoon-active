-- T-21: actual funded pro-rata distributions of closed-period operating profit.
CREATE TABLE tycoon.distribution(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),operation_id uuid UNIQUE NOT NULL REFERENCES rpg.operations(id),
 revision bigint NOT NULL,tick bigint NOT NULL,company uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 month_start date NOT NULL REFERENCES tycoon.month_close(month_start),holder uuid NOT NULL REFERENCES rpg.entities(id),
 recipient uuid NOT NULL REFERENCES rpg_ledger.accounts(id),other_recipient uuid REFERENCES rpg_ledger.accounts(id),
 currency text NOT NULL REFERENCES tycoon.treasury(currency),profit_minor numeric NOT NULL CHECK(profit_minor>=0),
 total_minor numeric NOT NULL CHECK(total_minor>0),share numeric NOT NULL CHECK(share>0 AND share<=1),
 holder_minor numeric NOT NULL CHECK(holder_minor>=0),other_minor numeric NOT NULL CHECK(other_minor>=0),
 holder_transfer uuid UNIQUE REFERENCES rpg_ledger.transfers(id),other_transfer uuid UNIQUE REFERENCES rpg_ledger.transfers(id),
 evidence jsonb NOT NULL,authority_snapshot jsonb NOT NULL,
 CHECK(total_minor=holder_minor+other_minor),CHECK((holder_minor=0)=(holder_transfer IS NULL)),CHECK((other_minor=0)=(other_transfer IS NULL))
);
CREATE INDEX distribution_period ON tycoon.distribution(company,month_start,revision);
CREATE FUNCTION tycoon.distribution_terms(v jsonb,p uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE;b rpg_ledger.accounts%ROWTYPE;c rpg_ledger.accounts%ROWTYPE;edge record;held numeric;holder_ref uuid;month_ref date;profit_value numeric;prior_value numeric;amount_value numeric;holder_value numeric;dp integer;scale_value numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['company','month','recipient','other_recipient','total_minor','actor','mandate','basis'],ARRAY['company','month','recipient','other_recipient','total_minor','actor','mandate','basis']);
 PERFORM rpg.nonempty(v->>'basis');month_ref:=(v->>'month')::date;amount_value:=tycoon.minor(v->'total_minor');
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'company')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'recipient')::uuid;
 SELECT * INTO edge FROM tycoon.ownership_forest(p,rev-1) x WHERE x.org=a.owner_id;
 PERFORM rpg.require(FOUND AND amount_value>0 AND a.nonnegative AND b.nonnegative AND a.denomination=b.denomination AND a.id<>b.id AND a.owner_id<>b.owner_id AND EXISTS(SELECT 1 FROM tycoon.treasury tr WHERE tr.currency=a.denomination AND tr.issuer NOT IN(a.id,b.id)),'actual invested company and funded shareholder distribution required');
 holder_ref:=edge.parent;held:=edge.edge_fraction;
 PERFORM rpg.require(b.owner_id=holder_ref AND held>0 AND held<=1,'distribution must pay immediate shareholder, not effective ultimate owner');
 IF held<1 THEN
  SELECT * INTO STRICT c FROM rpg_ledger.accounts WHERE id=nullif(v->>'other_recipient','')::uuid;
  PERFORM rpg.require(c.nonnegative AND c.denomination=a.denomination AND c.owner_id NOT IN(a.owner_id,b.owner_id) AND NOT tycoon.control_at(c.owner_id,p,rev-1) AND NOT EXISTS(SELECT 1 FROM tycoon.treasury tr WHERE tr.issuer=c.id),'actual outside shareholder settlement account required');
 ELSE PERFORM rpg.require(v->>'other_recipient'='','no external allocation for wholly owned company');END IF;
 SELECT (config#>'{modules,ledger,config,denominations}'->>a.denomination)::integer INTO STRICT dp FROM rpg.installation;
 scale_value:=power(10::numeric,dp);
 PERFORM rpg.require(v->>'month'=month_ref::text AND EXISTS(SELECT 1 FROM tycoon.month_close mc WHERE mc.month_start=month_ref AND mc.revision<rev),'actual closed period required');
 SELECT greatest(0,coalesce(sum(l.revenue_minor-l.paid_minor-l.due_minor),0)) INTO profit_value FROM tycoon.month_line l JOIN tycoon.operating_segment s ON s.id=l.segment_id WHERE s.company=a.id AND l.month_start=month_ref;
 SELECT coalesce(sum(x.total_minor),0) INTO prior_value FROM tycoon.distribution x WHERE x.company=a.id AND x.month_start=month_ref AND x.revision<rev;
 PERFORM rpg.require(amount_value+prior_value<=profit_value,'distribution exceeds actual undistributed closed operating profit');
 holder_value:=tycoon.round_minor(amount_value*held,1);
 RETURN jsonb_build_object('holder',holder_ref,'share',held::text,'profit_minor',profit_value::text,'total_minor',amount_value::text,'holder_minor',holder_value::text,'other_minor',(amount_value-holder_value)::text,'currency',a.denomination,'decimals',dp);
END $$;
CREATE FUNCTION tycoon.distribute(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid;f rpg.events%ROWTYPE;v jsonb;q jsonb;auth jsonb;company_ref uuid;recipient_ref uuid;other_ref uuid;dp integer;ht uuid;ot uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');controlled_value boolean;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.distribute');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t AND jsonb_array_length((SELECT request->'effects' FROM rpg.operations WHERE id=op))=2,'dedicated zero-time distribution required');
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.distribution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.distribution_terms(v,p,rev);company_ref:=(v->>'company')::uuid;recipient_ref:=(v->>'recipient')::uuid;other_ref:=nullif(v->>'other_recipient','')::uuid;dp:=(q->>'decimals')::integer;
 controlled_value:=tycoon.control_at((SELECT owner_id FROM rpg_ledger.accounts WHERE id=company_ref),p,rev-1);
 IF NOT controlled_value THEN PERFORM tycoon.guard(ctx,'tycoon.independent_operations');END IF;
 auth:=tycoon.operating_authority(ctx,p,(v->>'actor')::uuid,company_ref,'tycoon.distribute',nullif(v->>'mandate','')::uuid,controlled_value);
 PERFORM rpg.require(tycoon.available(company_ref)>=(q->>'total_minor')::numeric/power(10::numeric,dp),'distribution cannot spend reserved or unavailable cash');
 IF (q->>'holder_minor')::numeric>0 THEN ht:=tycoon.transfer(ctx,f.id,'distribution-holder',company_ref,recipient_ref,tycoon.major((q->>'holder_minor')::numeric,dp)::numeric);END IF;
 IF (q->>'other_minor')::numeric>0 THEN ot:=tycoon.transfer(ctx,f.id,'distribution-other',company_ref,other_ref,tycoon.major((q->>'other_minor')::numeric,dp)::numeric);END IF;
 INSERT INTO tycoon.distribution VALUES(f.id,op,rev,t,company_ref,(v->>'month')::date,(q->>'holder')::uuid,recipient_ref,other_ref,q->>'currency',(q->>'profit_minor')::numeric,(q->>'total_minor')::numeric,(q->>'share')::numeric,(q->>'holder_minor')::numeric,(q->>'other_minor')::numeric,ht,ot,v,auth);
 RETURN jsonb_build_object('status','distributed','holder_minor',q->>'holder_minor','other_minor',q->>'other_minor','currency',q->>'currency','rebate','0');
END $$;
CREATE FUNCTION tycoon.distribution_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.distribution x WHERE x.operation_id=op AND tid IN(x.holder_transfer,x.other_transfer))
$$;
CREATE FUNCTION tycoon.distribution_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE p uuid;op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;x tycoon.distribution%ROWTYPE;f rpg.events%ROWTYPE;q jsonb;tx rpg_ledger.transfers%ROWTYPE;dp integer;controlled_value boolean;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR x IN SELECT * FROM tycoon.distribution WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.id AND type='tycoon.distribution_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=x.tick;
  q:=tycoon.distribution_terms(f.data,p,rev);dp:=(q->>'decimals')::integer;
  controlled_value:=tycoon.control_at((SELECT owner_id FROM rpg_ledger.accounts WHERE id=x.company),p,rev-1);
  PERFORM rpg.require(x.revision=rev AND x.evidence=f.data AND x.company::text=f.data->>'company' AND x.month_start::text=f.data->>'month' AND x.recipient::text=f.data->>'recipient' AND x.other_recipient IS NOT DISTINCT FROM nullif(f.data->>'other_recipient','')::uuid AND x.holder::text=q->>'holder' AND x.currency=q->>'currency' AND x.profit_minor=(q->>'profit_minor')::numeric AND x.total_minor=(q->>'total_minor')::numeric AND x.share=(q->>'share')::numeric AND x.holder_minor=(q->>'holder_minor')::numeric AND x.other_minor=(q->>'other_minor')::numeric AND jsonb_array_length(req->'effects')=2 AND x.authority_snapshot->>'principal'=p::text AND x.authority_snapshot->>'actor'=f.data->>'actor' AND (controlled_value OR (req#>'{authorization,scopes}'?'tycoon.independent_operations' AND x.authority_snapshot=tycoon.independent_management(p,(f.data->>'actor')::uuid,x.company,nullif(f.data->>'mandate','')::uuid,rev,'tycoon.distribute'))),'distribution evidence mismatch');
  IF x.holder_minor>0 THEN
   SELECT * INTO STRICT tx FROM rpg_ledger.transfers WHERE id=x.holder_transfer;
   PERFORM rpg.require(tx.id=tycoon.id_for(x.id,'distribution-holder') AND tx.operation_id=op AND tx.revision=rev AND tx.tick=x.tick AND tx.debit=x.company AND tx.credit=x.recipient AND tx.denomination=x.currency AND tx.amount*power(10::numeric,dp)=x.holder_minor,'distribution holder transfer mismatch');
  END IF;
  IF x.other_minor>0 THEN
   SELECT * INTO STRICT tx FROM rpg_ledger.transfers WHERE id=x.other_transfer;
   PERFORM rpg.require(tx.id=tycoon.id_for(x.id,'distribution-other') AND tx.operation_id=op AND tx.revision=rev AND tx.tick=x.tick AND tx.debit=x.company AND tx.credit=x.other_recipient AND tx.denomination=x.currency AND tx.amount*power(10::numeric,dp)=x.other_minor,'distribution outside transfer mismatch');
  END IF;
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers z WHERE z.operation_id=op AND z.id IS DISTINCT FROM x.holder_transfer AND z.id IS DISTINCT FROM x.other_transfer),'distribution contains unrelated transfers');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.distribution WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.distribute'),'distribution coverage');
 RETURN jsonb_build_object('status','ok','distributions',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.id),'[]') FROM tycoon.distribution z WHERE operation_id=op)));
END $$;
ALTER TABLE tycoon.distribution ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.distribution FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES('tycoon.distribute','tycoon','tycoon.distribute(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
