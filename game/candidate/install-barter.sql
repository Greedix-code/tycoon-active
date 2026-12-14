CREATE FUNCTION tycoon.barter_terms(v jsonb,p uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE out_ref uuid:=(v->>'outgoing_asset')::uuid;in_ref uuid:=(v->>'incoming_asset')::uuid;other uuid:=(v->>'counterparty')::uuid;
 a tycoon.title_step%ROWTYPE;b tycoon.title_step%ROWTYPE;rr1 rpg.records%ROWTYPE;rr2 rpg.records%ROWTYPE;currency_value text:=v->>'currency';value_minor numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','counterparty','outgoing_asset','incoming_asset','outgoing_prior','incoming_prior','outgoing_title','incoming_title','incoming_leg','currency','amount_minor','valuation_basis','basis','consent'],ARRAY['principal','counterparty','outgoing_asset','incoming_asset','outgoing_prior','incoming_prior','outgoing_title','incoming_title','incoming_leg','currency','amount_minor','valuation_basis','basis','consent']);
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require(v->>'principal'=p::text AND v->'consent'='true'::jsonb AND other<>p AND NOT tycoon.control_at(other,p,rev-1) AND out_ref<>in_ref AND EXISTS(SELECT 1 FROM rpg.entities WHERE id=other AND NOT archived),'actual voluntary independent exchange required');
 a:=tycoon.title_at(out_ref,rev-1);b:=tycoon.title_at(in_ref,rev-1);
 PERFORM rpg.require(a.id IS NOT NULL AND a.to_owner=p AND a.id::text=v->>'outgoing_prior' AND b.id IS NOT DISTINCT FROM nullif(v->>'incoming_prior','')::uuid AND (b.id IS NULL OR b.to_owner=other) AND NOT tycoon.inventory_stored(out_ref,rev-1) AND NOT tycoon.inventory_stored(in_ref,rev-1),'actual transferable prior titles required; withdraw stored asset first');
 SELECT * INTO STRICT rr1 FROM rpg.records WHERE id=(v->>'outgoing_title')::uuid AND revision=rev AND visibility='private';
 SELECT * INTO STRICT rr2 FROM rpg.records WHERE id=(v->>'incoming_title')::uuid AND revision=rev AND visibility='private';
 rr1:=tycoon.title_record(rr1.id,out_ref,other,rr1.data->>'denomination');
 rr2:=tycoon.title_record(rr2.id,in_ref,p,rr2.data->>'denomination');
 IF currency_value='' THEN
  PERFORM rpg.require(v->>'amount_minor'='' AND v->>'valuation_basis'='','unknown monetary basis must remain unresolved');
 ELSE
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=currency_value) AND tycoon.minor(v->'amount_minor')>0,'actual agreed accepted denomination required');PERFORM rpg.nonempty(v->>'valuation_basis');
 END IF;
 RETURN jsonb_build_object('outgoing',to_jsonb(rr1),'incoming',to_jsonb(rr2));
END $$;
CREATE FUNCTION tycoon.barter_value_terms(v jsonb,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE curr text:=v->>'currency';amt numeric:=tycoon.minor(v->'amount_minor');dp integer;g numeric;d numeric;
BEGIN
 PERFORM rpg.nonempty(v->>'valuation_basis');
 PERFORM rpg.require(amt>0 AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=curr),'genuine positive agreed value in accepted denomination required');
 SELECT (config#>'{modules,ledger,config,denominations}'->>curr)::integer INTO STRICT dp FROM rpg.installation;
 g:=tycoon.major(2*amt,dp)::numeric;d:=tycoon.debt_before(curr,rev);
 RETURN jsonb_build_object('currency',curr,'amount_minor',amt::text,'gross',g::text,'debt_before',d::text,'net',greatest(0,g-d)::text,'debt_after',greatest(0,d-g)::text);
END $$;
CREATE FUNCTION tycoon.barter_credit(ctx jsonb,fid uuid,bid uuid,v jsonb) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE q jsonb;tr tycoon.treasury%ROWTYPE;tid uuid;rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;
BEGIN
 q:=tycoon.barter_value_terms(v,rev);SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=q->>'currency';
 IF (q->>'net')::numeric>0 THEN tid:=tycoon.transfer(ctx,fid,'barter-rebate',tr.issuer,tr.beneficiary,(q->>'net')::numeric);END IF;
 INSERT INTO tycoon.barter_basis VALUES(fid,bid,op,rev,rpg.uint(ctx->'tick'),q->>'currency',(q->>'amount_minor')::numeric,(q->>'gross')::numeric,(q->>'debt_before')::numeric,(q->>'net')::numeric,(q->>'debt_after')::numeric,tid,v);
END $$;
CREATE FUNCTION tycoon.exchange_barter(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid;f rpg.events%ROWTYPE;leg rpg.events%ROWTYPE;v jsonb;q jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');other uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.exchange_barter');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t AND jsonb_array_length((SELECT request->'effects' FROM rpg.operations WHERE id=op))=5,'dedicated atomic zero-time barter required');
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.barter_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.barter_terms(v,p,rev);other:=(v->>'counterparty')::uuid;
 SELECT * INTO STRICT leg FROM rpg.events WHERE id=(v->>'incoming_leg')::uuid AND type='tycoon.barter_leg' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t AND data->>'barter_id'=f.id::text;
 INSERT INTO tycoon.barter VALUES(f.id,leg.id,op,rev,t,p,other,(v->>'outgoing_asset')::uuid,(v->>'incoming_asset')::uuid,v,q);
 INSERT INTO tycoon.title_step VALUES(f.id,(v->>'outgoing_asset')::uuid,(v->>'outgoing_prior')::uuid,p,other,(v->>'outgoing_title')::uuid,'barter',op,rev,t,NULL,NULL,NULL,q->'outgoing',v);
 INSERT INTO tycoon.title_step VALUES(leg.id,(v->>'incoming_asset')::uuid,nullif(v->>'incoming_prior','')::uuid,other,p,(v->>'incoming_title')::uuid,'barter',op,rev,t,NULL,NULL,NULL,q->'incoming',v);
 IF v->>'currency'<>'' THEN PERFORM tycoon.barter_credit(ctx,f.id,f.id,v);END IF;
 RETURN jsonb_build_object('status','exchanged','basis',CASE WHEN v->>'currency'='' THEN 'unresolved' ELSE 'settled' END,'asset_id',v->>'incoming_asset');
END $$;
CREATE FUNCTION tycoon.resolve_barter(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;b tycoon.barter%ROWTYPE;v jsonb;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.resolve_barter');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t AND jsonb_array_length((SELECT request->'effects' FROM rpg.operations WHERE id=op))=2,'dedicated reviewed barter basis required');
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.barter_basis_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;PERFORM rpg.keys(v,ARRAY['barter_id','currency','amount_minor','valuation_basis'],ARRAY['barter_id','currency','amount_minor','valuation_basis']);
 SELECT * INTO STRICT b FROM tycoon.barter WHERE id=(v->>'barter_id')::uuid AND revision<rev AND evidence->>'currency'='';
 PERFORM tycoon.barter_credit(ctx,f.id,b.id,v);
 RETURN jsonb_build_object('status','settled','barter_id',b.id);
END $$;
CREATE FUNCTION tycoon.barter_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.barter_basis x WHERE x.operation_id=op AND x.transfer_id=tid)
$$;
CREATE FUNCTION tycoon.barter_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;b tycoon.barter%ROWTYPE;x tycoon.barter_basis%ROWTYPE;f rpg.events%ROWTYPE;leg rpg.events%ROWTYPE;q jsonb;v jsonb;tx rpg_ledger.transfers%ROWTYPE;tr tycoon.treasury%ROWTYPE;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR b IN SELECT * FROM tycoon.barter WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=b.id AND type='tycoon.barter_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=b.tick;
  v:=f.data;q:=tycoon.barter_terms(v,p,rev);
  SELECT * INTO STRICT leg FROM rpg.events WHERE id=b.incoming_leg AND type='tycoon.barter_leg' AND visibility='private' AND operation_id=op AND revision=rev AND tick=b.tick AND data->>'barter_id'=b.id::text;
  PERFORM rpg.require(b.principal=p AND b.revision=rev AND b.evidence=v AND b.terms=q AND b.counterparty::text=v->>'counterparty' AND b.outgoing_asset::text=v->>'outgoing_asset' AND b.incoming_asset::text=v->>'incoming_asset' AND b.incoming_leg::text=v->>'incoming_leg' AND jsonb_array_length(req->'effects')=5,'barter evidence mismatch');
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.title_step s WHERE s.id=b.id AND s.kind='barter' AND s.operation_id=op AND s.asset_id=b.outgoing_asset AND s.prior_step::text=v->>'outgoing_prior' AND s.from_owner=p AND s.to_owner=b.counterparty AND s.title_id::text=v->>'outgoing_title' AND s.snapshot=q->'outgoing' AND s.evidence=v AND s.tick=b.tick)
   AND EXISTS(SELECT 1 FROM tycoon.title_step s WHERE s.id=b.incoming_leg AND s.kind='barter' AND s.operation_id=op AND s.asset_id=b.incoming_asset AND s.prior_step IS NOT DISTINCT FROM nullif(v->>'incoming_prior','')::uuid AND s.from_owner=b.counterparty AND s.to_owner=p AND s.title_id::text=v->>'incoming_title' AND s.snapshot=q->'incoming' AND s.evidence=v AND s.tick=b.tick),'actual both title legs required');
  PERFORM rpg.require((v->>'currency'<>'')=EXISTS(SELECT 1 FROM tycoon.barter_basis z WHERE z.barter_id=b.id AND z.operation_id=op),'agreed basis coverage');
 END LOOP;
 FOR x IN SELECT * FROM tycoon.barter_basis WHERE operation_id=op LOOP
  SELECT * INTO STRICT b FROM tycoon.barter WHERE id=x.barter_id;
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.id AND visibility='private' AND operation_id=op AND revision=rev AND tick=x.tick;
  v:=f.data;q:=tycoon.barter_value_terms(v,rev);
  PERFORM rpg.require(x.revision=rev AND x.evidence=v AND x.currency=q->>'currency' AND x.amount_minor=(q->>'amount_minor')::numeric AND x.gross=(q->>'gross')::numeric AND x.debt_before=(q->>'debt_before')::numeric AND x.net=(q->>'net')::numeric AND x.debt_after=(q->>'debt_after')::numeric AND ((f.type='tycoon.barter_fact' AND b.id=x.id AND b.operation_id=op) OR (f.type='tycoon.barter_basis_fact' AND b.revision<rev AND b.evidence->>'currency'='' AND v->>'barter_id'=b.id::text AND jsonb_array_length(req->'effects')=2)),'actual agreed barter rebate mismatch');
  IF x.net>0 THEN
   SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=x.currency;SELECT * INTO STRICT tx FROM rpg_ledger.transfers WHERE id=x.transfer_id;
   PERFORM rpg.require(tx.id=tycoon.id_for(x.id,'barter-rebate') AND tx.operation_id=op AND tx.revision=rev AND tx.tick=x.tick AND tx.debit=tr.issuer AND tx.credit=tr.beneficiary AND tx.denomination=x.currency AND tx.amount=x.net,'barter rebate transfer mismatch');
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.barter WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') z WHERE z->>'action'='tycoon.exchange_barter') AND (SELECT count(*) FROM tycoon.title_step WHERE operation_id=op AND kind='barter')=2*(SELECT count(*) FROM tycoon.barter WHERE operation_id=op) AND (SELECT count(*) FROM tycoon.barter_basis bb JOIN tycoon.barter bt ON bt.id=bb.barter_id WHERE bb.operation_id=op AND bt.operation_id<>op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') z WHERE z->>'action'='tycoon.resolve_barter'),'barter action coverage');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers z WHERE z.operation_id=op AND (EXISTS(SELECT 1 FROM tycoon.barter WHERE operation_id=op) OR EXISTS(SELECT 1 FROM tycoon.barter_basis WHERE operation_id=op)) AND NOT tycoon.barter_transfer_link(op,z.id)),'barter contains unrelated transfers');
 RETURN jsonb_build_object('status','ok','barter',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.id),'[]') FROM tycoon.barter z WHERE z.operation_id=op)),'basis',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.id),'[]') FROM tycoon.barter_basis z WHERE z.operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_barter(i uuid,rev bigint,epoch bigint,cfg text,ref uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;b tycoon.barter%ROWTYPE;x tycoon.barter_basis%ROWTYPE;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT * INTO STRICT b FROM tycoon.barter WHERE id=ref;SELECT * INTO x FROM tycoon.barter_basis WHERE barter_id=ref;
 RETURN jsonb_build_object('revision',rev::text,'barter_id',ref,'received_asset',b.incoming_asset,'basis',CASE WHEN x.id IS NULL THEN 'unresolved' ELSE 'settled' END,'currency',x.currency,'agreed_minor',x.amount_minor::text,'rebate_cash',x.net::text);
END $$;
ALTER TABLE tycoon.barter ENABLE ROW LEVEL SECURITY;ALTER TABLE tycoon.barter_basis ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.barter FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.barter_basis FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES('tycoon.exchange_barter','tycoon','tycoon.exchange_barter(jsonb,jsonb)'),('tycoon.resolve_barter','tycoon','tycoon.resolve_barter(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
