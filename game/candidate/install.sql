-- Phase 9C candidate. Intentionally testing-only until all production gates pass.
-- Install on a NEW disposable core + ledger database, never a live campaign.
CREATE SCHEMA tycoon;
REVOKE ALL ON SCHEMA tycoon FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA tycoon REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA tycoon REVOKE ALL ON TABLES FROM PUBLIC;
CREATE TABLE tycoon.authority (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton), principal uuid NOT NULL REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE TABLE tycoon.treasury (
 currency text PRIMARY KEY, beneficiary uuid NOT NULL UNIQUE REFERENCES rpg_ledger.accounts(id),
 issuer uuid NOT NULL UNIQUE REFERENCES rpg_ledger.accounts(id), operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE TABLE tycoon.control (
 owner_id uuid PRIMARY KEY REFERENCES rpg.entities(id), evidence_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id), fraction numeric NOT NULL CHECK(fraction>0 AND fraction<=1), snapshot jsonb NOT NULL
);
CREATE TABLE tycoon.finance (
 seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE, id uuid PRIMARY KEY REFERENCES rpg.records(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id), revision bigint NOT NULL,
 source_id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),
 kind text NOT NULL CHECK(kind IN ('payment','refund')), original_id uuid REFERENCES tycoon.finance(id),
 debit uuid NOT NULL REFERENCES rpg_ledger.accounts(id), credit uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 currency text NOT NULL REFERENCES tycoon.treasury(currency), amount numeric NOT NULL CHECK(amount>0),
 eligible boolean NOT NULL, rate numeric NOT NULL CHECK(rate>=0), gross_rebate numeric NOT NULL CHECK(gross_rebate>=0),
 net_system numeric NOT NULL, debt_before numeric NOT NULL CHECK(debt_before>=0), debt_after numeric NOT NULL CHECK(debt_after>=0),
 principal uuid NOT NULL REFERENCES rpg.entities(id), actor uuid NOT NULL REFERENCES rpg.entities(id),
 mandate_id uuid, evidence jsonb NOT NULL, authority_snapshot jsonb NOT NULL,
 external_id uuid NOT NULL UNIQUE REFERENCES rpg_ledger.transfers(id), system_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),
 CHECK((kind='refund')=(original_id IS NOT NULL)), CHECK((net_system=0)=(system_id IS NULL))
);
CREATE INDEX finance_original ON tycoon.finance(original_id);
CREATE INDEX finance_operation ON tycoon.finance(operation_id);
CREATE INDEX finance_currency_seq ON tycoon.finance(currency,seq DESC);
CREATE FUNCTION tycoon.id_for(source uuid,domain text) RETURNS uuid LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT md5(source::text||':tycoon.candidate.v1:'||domain)::uuid
$$;
CREATE FUNCTION tycoon.decimal(p jsonb) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(jsonb_typeof(p)='string' AND p#>>'{}'~'^(0|[1-9][0-9]*)(\.[0-9]+)?$' AND length(p#>>'{}')<=100,'invalid exact decimal');
 RETURN (p#>>'{}')::numeric;
END $$;
CREATE FUNCTION tycoon.validate(ctx jsonb,cfg jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.keys(cfg,ARRAY['mode'],ARRAY['mode']);
 PERFORM rpg.require(cfg->>'mode'='candidate-testing-only','candidate not launch-approved');
 RETURN '{"status":"ok"}';
END $$;
CREATE FUNCTION tycoon.guard(ctx jsonb,action_name text) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.installation i WHERE i.id=(ctx->>'installation_id')::uuid AND i.config_digest=ctx->>'config_digest' AND ((i.lifecycle='testing' AND i.config#>>'{modules,tycoon,config,mode}'='candidate-testing-only') OR (i.lifecycle='active' AND i.config#>>'{modules,tycoon,config,mode}'='production' AND i.config#>'{modules,tycoon,config,genesis_required}'='true'::jsonb))) AND (ctx#>'{authorization,scopes}')?action_name,'matching installation lifecycle, mode and action authority required');
END $$;
CREATE FUNCTION tycoon.private_record(rid uuid,typ text) RETURNS rpg.records LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE;
BEGIN
 SELECT * INTO STRICT r FROM rpg.records WHERE id=rid AND type=typ AND NOT archived AND visibility='private';
 RETURN r;
END $$;
CREATE FUNCTION tycoon.is_controlled(owner uuid,p uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT owner=p OR EXISTS(SELECT 1 FROM tycoon.control c WHERE c.owner_id=owner)
$$;
CREATE FUNCTION tycoon.establish(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid; item jsonb; a rpg_ledger.accounts%ROWTYPE; b rpg_ledger.accounts%ROWTYPE;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.establish');
 PERFORM rpg.keys(d,ARRAY['principal','treasuries'],ARRAY['principal','treasuries']);
 PERFORM rpg.require((ctx->>'tick')='0' AND NOT EXISTS(SELECT 1 FROM tycoon.authority) AND jsonb_typeof(d->'treasuries')='array' AND jsonb_array_length(d->'treasuries')>0,'one-time candidate establishment');
 p:=(d->>'principal')::uuid;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM rpg.entities WHERE id=p AND type='tycoon.actor' AND NOT archived),'invalid principal');
 INSERT INTO tycoon.authority(principal,operation_id) VALUES(p,(ctx->>'request_id')::uuid);
 FOR item IN SELECT value FROM jsonb_array_elements(d->'treasuries') LOOP
  PERFORM rpg.keys(item,ARRAY['beneficiary','issuer'],ARRAY['beneficiary','issuer']);
  SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(item->>'beneficiary')::uuid;
  SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(item->>'issuer')::uuid;
  PERFORM rpg.require(a.owner_id=p AND a.nonnegative AND b.owner_id<>p AND NOT b.nonnegative AND a.denomination=b.denomination AND a.id<>b.id,'invalid treasury accounts');
  INSERT INTO tycoon.treasury VALUES(a.denomination,a.id,b.id,(ctx->>'request_id')::uuid);
 END LOOP;
 RETURN jsonb_build_object('status','established','principal',p);
END $$;
CREATE FUNCTION tycoon.register_control(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE; p uuid; owner uuid; frac numeric;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.register_control');
 PERFORM rpg.keys(d,ARRAY['evidence_id'],ARRAY['evidence_id']);
 SELECT principal INTO STRICT p FROM tycoon.authority;
 r:=tycoon.private_record((d->>'evidence_id')::uuid,'tycoon.control_evidence');
 PERFORM rpg.keys(r.data,ARRAY['principal','organization','ownership_fraction','control_basis'],ARRAY['principal','organization','ownership_fraction','control_basis']);
 owner:=(r.data->>'organization')::uuid; frac:=tycoon.decimal(r.data->'ownership_fraction');
 PERFORM rpg.require(r.entity_id=p AND (r.data->>'principal')::uuid=p AND owner<>p AND frac>0 AND frac<=1 AND ((frac>0.5 AND r.data->>'control_basis'='majority') OR r.data->>'control_basis'='verified_governance') AND EXISTS(SELECT 1 FROM rpg.entities WHERE id=owner AND type='tycoon.organization' AND NOT archived) AND NOT EXISTS(SELECT 1 FROM tycoon.treasury t JOIN rpg_ledger.accounts a ON a.id=t.issuer WHERE a.owner_id=owner),'invalid control evidence');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.equity_step WHERE organization=owner) AND NOT EXISTS(SELECT 1 FROM tycoon.control_change WHERE organization=owner) AND NOT EXISTS(SELECT 1 FROM tycoon.subsidiary_edges(9223372036854775807) x WHERE x.child=owner),'existing ownership history requires explicit amendment');
 INSERT INTO tycoon.control VALUES(owner,r.id,(ctx->>'request_id')::uuid,frac,to_jsonb(r));
 RETURN jsonb_build_object('owner_id',owner,'evidence_id',r.id);
END $$;
-- Scope is checked at every ancestor, not simply on the user-supplied leaf.
-- Empty parent string denotes direct delegation by principal. Empty revoked tick denotes no revocation.
CREATE FUNCTION tycoon.mandate_snapshot(ctx jsonb,p uuid,actor uuid,account uuid,action_name text,leaf uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE; v jsonb; s jsonb; cur uuid:=leaf; seen uuid[]:='{}'; prev_actor uuid:=actor; prev_actions text[]; prev_accounts text[]; acts text[]; accounts text[]; reserved text[]; t bigint:=rpg.uint(ctx->'tick'); chain jsonb:='[]';
BEGIN
 IF actor=p AND leaf IS NULL THEN
  PERFORM rpg.require((ctx#>'{authorization,scopes}')?action_name,'principal scope absent');
  RETURN jsonb_build_object('principal',p,'actor',actor,'chain','[]'::jsonb);
 END IF;
 PERFORM rpg.require(leaf IS NOT NULL AND (ctx#>'{authorization,mandates}')?(leaf::text),'missing authorized leaf mandate');
 LOOP
  PERFORM rpg.require(NOT(cur=ANY(seen)),'cyclic mandate');
  seen:=array_append(seen,cur); r:=tycoon.private_record(cur,'tycoon.mandate'); v:=r.data;
  PERFORM rpg.keys(v,ARRAY['principal','scope','reserved','parent','effective_tick','revoked_tick'],ARRAY['principal','scope','reserved','parent','effective_tick','revoked_tick']);
  s:=v->'scope'; PERFORM rpg.keys(s,ARRAY['actions','accounts','delegator'],ARRAY['actions','accounts','delegator']);
  acts:=rpg.text_array(s->'actions'); accounts:=rpg.text_array(s->'accounts'); reserved:=rpg.text_array(v->'reserved');
  PERFORM rpg.require((v->>'principal')::uuid=p AND r.entity_id=prev_actor AND action_name=ANY(acts) AND account::text=ANY(accounts) AND NOT(action_name=ANY(reserved)) AND rpg.uint(v->'effective_tick')<=t AND (v->>'revoked_tick'='' OR rpg.uint(v->'revoked_tick')>t),'mandate inactive, out of scope or reserved');
  PERFORM rpg.require(prev_actions IS NULL OR (acts@>prev_actions AND accounts@>prev_accounts),'subdelegation expansion');
  chain:=chain||jsonb_build_array(jsonb_build_object('id',r.id,'entity_id',r.entity_id,'revision',r.revision,'data',v));
  prev_actor:=(s->>'delegator')::uuid; prev_actions:=acts; prev_accounts:=accounts;
  IF v->>'parent'='' THEN
   PERFORM rpg.require(prev_actor=p,'root not delegated by principal');
   EXIT;
  END IF;
  cur:=(v->>'parent')::uuid;
 END LOOP;
 RETURN jsonb_build_object('principal',p,'actor',actor,'chain',chain);
END $$;
CREATE FUNCTION tycoon.balance(a uuid) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT balance FROM rpg_ledger.balances WHERE id=a
$$;
CREATE FUNCTION tycoon.debt(c text) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT f.debt_after FROM tycoon.finance f WHERE f.currency=c ORDER BY f.seq DESC LIMIT 1),0)
$$;
CREATE FUNCTION tycoon.transfer(ctx jsonb,source uuid,domain text,a uuid,b uuid,amount numeric) RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE id uuid:=tycoon.id_for(source,domain);
BEGIN
 PERFORM rpg.require(amount>0,'positive transfer required');
 PERFORM rpg.module_action('ledger.transfer',ctx,jsonb_build_object('id',id,'debit',a,'credit',b,'amount',amount::text));
 RETURN id;
END $$;
-- A commercial fact is a trusted GM attestation of an actual occurrence, not an eligibility flag.
CREATE FUNCTION tycoon.commercial_source(ctx jsonb,v jsonb,kind text,a uuid,b uuid,amount numeric) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE e rpg.events%ROWTYPE; sid uuid:=(v->>'actual_basis')::uuid;
BEGIN
 SELECT * INTO STRICT e FROM rpg.events WHERE id=sid AND type='tycoon.commercial_fact' AND visibility='private';
 PERFORM rpg.keys(e.data,ARRAY['kind','debit','credit','amount','classification','evidence'],ARRAY['kind','debit','credit','amount','classification','evidence']);
 PERFORM rpg.nonempty(e.data->>'evidence');
 PERFORM rpg.require(e.tick<=rpg.uint(ctx->'tick') AND e.revision<=(ctx->>'revision')::bigint AND e.data->>'kind'=kind AND (e.data->>'debit')::uuid=a AND (e.data->>'credit')::uuid=b AND tycoon.decimal(e.data->'amount')=amount AND e.data->>'classification'=CASE WHEN kind='payment' THEN v->>'classification' ELSE 'refund' END AND NOT EXISTS(SELECT 1 FROM tycoon.finance WHERE source_id=sid),'invalid or consumed commercial fact');
 RETURN sid;
END $$;

CREATE FUNCTION tycoon.payment(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE; v jsonb; p uuid; actor uuid; mid uuid; a rpg_ledger.accounts%ROWTYPE; b rpg_ledger.accounts%ROWTYPE; tr tycoon.treasury%ROWTYPE; amount numeric; gross numeric; debt0 numeric; debt1 numeric; net numeric; rate numeric; eligible boolean; auth jsonb; eid uuid; sid uuid; f tycoon.finance%ROWTYPE; classification text; source_id uuid; segment uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.payment');
 PERFORM rpg.keys(d,ARRAY['intent_id'],ARRAY['intent_id']);
 r:=tycoon.private_record((d->>'intent_id')::uuid,'tycoon.payment_intent'); v:=r.data;
 PERFORM rpg.keys(v,ARRAY['actor','mandate','debit','credit','amount','classification','actual_basis','segment_id'],ARRAY['actor','mandate','debit','credit','amount','classification','actual_basis']);
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.finance WHERE id=r.id),'payment already settled');
 SELECT principal INTO STRICT p FROM tycoon.authority;
 actor:=(v->>'actor')::uuid; mid:=nullif(v->>'mandate','')::uuid; classification:=v->>'classification';
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'debit')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'credit')::uuid;
 SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=a.denomination;
 amount:=tycoon.decimal(v->'amount'); segment:=nullif(v->>'segment_id','')::uuid;
 PERFORM rpg.nonempty(v->>'actual_basis');
 PERFORM rpg.require(r.entity_id=a.owner_id AND a.nonnegative AND a.denomination=b.denomination AND a.id<>b.id AND a.id<>tr.issuer AND b.id<>tr.issuer AND (tycoon.is_controlled(a.owner_id,p) OR (segment IS NOT NULL AND EXISTS(SELECT 1 FROM tycoon.operating_segment s WHERE s.id=segment AND NOT s.rebate_eligible))) AND amount>0 AND tycoon.available(a.id,segment)>=amount AND classification IN ('external','internal','circular'),'invalid actual or unfunded payment');
 PERFORM tycoon.validate_operating_payment(ctx,segment,a.id,b.id,classification);
 source_id:=tycoon.commercial_source(ctx,v,'payment',a.id,b.id,amount);
 IF NOT tycoon.is_controlled(a.owner_id,p) THEN PERFORM tycoon.guard(ctx,'tycoon.independent_operations');auth:=tycoon.independent_management(p,actor,a.id,mid,(ctx->>'revision')::bigint,'tycoon.payment');ELSE auth:=tycoon.mandate_snapshot(ctx,p,actor,a.id,'tycoon.payment',mid);END IF;
 eligible:=tycoon.is_controlled(a.owner_id,p) AND classification='external' AND NOT tycoon.is_controlled(b.owner_id,p) AND a.owner_id<>b.owner_id;
 rate:=CASE WHEN eligible THEN 2 ELSE 0 END; gross:=amount*rate; debt0:=tycoon.debt(a.denomination); net:=greatest(0,gross-debt0); debt1:=greatest(0,debt0-gross);
 eid:=tycoon.transfer(ctx,r.id,'external',a.id,b.id,amount);
 IF net>0 THEN sid:=tycoon.transfer(ctx,r.id,'system',tr.issuer,tr.beneficiary,net); END IF;
 INSERT INTO tycoon.finance(id,operation_id,revision,source_id,kind,original_id,debit,credit,currency,amount,eligible,rate,gross_rebate,net_system,debt_before,debt_after,principal,actor,mandate_id,evidence,authority_snapshot,external_id,system_id)
 VALUES(r.id,(ctx->>'request_id')::uuid,(ctx->>'revision')::bigint,source_id,'payment',NULL,a.id,b.id,a.denomination,amount,eligible,rate,gross,net,debt0,debt1,p,actor,mid,jsonb_build_object('record',to_jsonb(r),'payer_controlled',tycoon.is_controlled(a.owner_id,p),'recipient_controlled',tycoon.is_controlled(b.owner_id,p),'payer_owner',a.owner_id,'recipient_owner',b.owner_id),auth,eid,sid) RETURNING * INTO f;
 IF segment IS NOT NULL THEN INSERT INTO tycoon.operating_payment VALUES(f.id,segment,(ctx->>'request_id')::uuid); END IF;
 RETURN jsonb_build_object('id',f.id,'amount',amount::text,'rebate',gross::text,'rebate_cash',net::text,'rebate_obligation',debt1::text,'currency',a.denomination);
END $$;
CREATE FUNCTION tycoon.refund(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE; v jsonb; orig tycoon.finance%ROWTYPE; p uuid; actor uuid; mid uuid; tr tycoon.treasury%ROWTYPE; amount numeric; reversed numeric; gross numeric; debt0 numeric; debt1 numeric; paid numeric; auth jsonb; eid uuid; sid uuid; source_id uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.refund');
 PERFORM rpg.keys(d,ARRAY['intent_id'],ARRAY['intent_id']);
 r:=tycoon.private_record((d->>'intent_id')::uuid,'tycoon.refund_intent'); v:=r.data;
 PERFORM rpg.keys(v,ARRAY['actor','mandate','original_id','amount','actual_basis'],ARRAY['actor','mandate','original_id','amount','actual_basis']);
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.finance WHERE id=r.id),'refund already settled');
 SELECT * INTO STRICT orig FROM tycoon.finance WHERE id=(v->>'original_id')::uuid AND kind='payment';
 SELECT principal INTO STRICT p FROM tycoon.authority; SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=orig.currency;
 actor:=(v->>'actor')::uuid; mid:=nullif(v->>'mandate','')::uuid; amount:=tycoon.decimal(v->'amount');
 SELECT coalesce(sum(f.amount),0) INTO reversed FROM tycoon.finance f WHERE f.original_id=orig.id;
 PERFORM rpg.nonempty(v->>'actual_basis');
 PERFORM rpg.require(orig.principal=p AND r.entity_id=(SELECT owner_id FROM rpg_ledger.accounts WHERE id=orig.debit) AND amount>0 AND reversed+amount<=orig.amount,'invalid cumulative refund');
 source_id:=tycoon.commercial_source(ctx,v,'refund',orig.credit,orig.debit,amount);
 IF NOT tycoon.is_controlled((SELECT owner_id FROM rpg_ledger.accounts WHERE id=orig.debit),p) AND orig.evidence->'payer_controlled'='false'::jsonb THEN PERFORM tycoon.guard(ctx,'tycoon.independent_operations');auth:=tycoon.independent_management(p,actor,orig.debit,mid,(ctx->>'revision')::bigint,'tycoon.refund');ELSE auth:=tycoon.mandate_snapshot(ctx,p,actor,orig.debit,'tycoon.refund',mid);END IF;
 gross:=amount*orig.rate; debt0:=tycoon.debt(orig.currency);
 PERFORM rpg.require(tycoon.available(orig.credit)>=amount,'refund would consume reserved funds');
 eid:=tycoon.transfer(ctx,r.id,'external',orig.credit,orig.debit,amount);
 paid:=least(gross,greatest(0,tycoon.available(tr.beneficiary))); debt1:=debt0+gross-paid;
 IF paid>0 THEN sid:=tycoon.transfer(ctx,r.id,'system',tr.beneficiary,tr.issuer,paid); END IF;
 INSERT INTO tycoon.finance(id,operation_id,revision,source_id,kind,original_id,debit,credit,currency,amount,eligible,rate,gross_rebate,net_system,debt_before,debt_after,principal,actor,mandate_id,evidence,authority_snapshot,external_id,system_id)
 VALUES(r.id,(ctx->>'request_id')::uuid,(ctx->>'revision')::bigint,source_id,'refund',orig.id,orig.credit,orig.debit,orig.currency,amount,orig.eligible,orig.rate,gross,-paid,debt0,debt1,p,actor,mid,jsonb_build_object('record',to_jsonb(r),'prior_reversed',reversed),auth,eid,sid);
 RETURN jsonb_build_object('id',r.id,'amount',amount::text,'clawback',gross::text,'clawback_paid',paid::text,'rebate_obligation',debt1::text,'currency',orig.currency);
END $$;
CREATE FUNCTION tycoon.finance_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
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
   AND NOT EXISTS(SELECT 1 FROM tycoon.finance f2 WHERE f2.operation_id=op AND t.id IN (f2.external_id,f2.system_id)) AND NOT tycoon.period_transfer_link(op,t.id) AND NOT tycoon.economic_transfer_link(op,t.id) AND NOT tycoon.title_transfer_link(op,t.id) AND NOT tycoon.equity_transfer_link(op,t.id) AND NOT tycoon.genesis_transfer_link(op,t.id) AND NOT tycoon.subsidiary_transfer_link(op,t.id) AND NOT tycoon.distribution_transfer_link(op,t.id) AND NOT tycoon.barter_transfer_link(op,t.id)),'unverified controlled ledger transfer');
 END IF;
 RETURN jsonb_build_object('status','ok','authority_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY principal),'[]') FROM tycoon.authority a WHERE operation_id=op)),'treasury_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY currency),'[]') FROM tycoon.treasury t WHERE operation_id=op)),'control_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY owner_id),'[]') FROM tycoon.control c WHERE operation_id=op)),'finance_digest',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.seq),'[]') FROM tycoon.finance z WHERE z.operation_id=op)));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['authority','treasury','control','finance'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.modules VALUES('tycoon','0.2.0-candidate','tycoon.validate(jsonb,jsonb)','tycoon.verify(jsonb,jsonb)');
INSERT INTO rpg.handlers VALUES
 ('tycoon.establish','tycoon','tycoon.establish(jsonb,jsonb)'),
 ('tycoon.register_control','tycoon','tycoon.register_control(jsonb,jsonb)'),
 ('tycoon.payment','tycoon','tycoon.payment(jsonb,jsonb)'),
 ('tycoon.refund','tycoon','tycoon.refund(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
