CREATE FUNCTION tycoon.minor(p jsonb) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE v numeric:=tycoon.decimal(p);
BEGIN
 PERFORM rpg.require(scale(v)=0,'minor units must be integer strings');
 RETURN v;
END $$;
CREATE FUNCTION tycoon.round_minor(n numeric,d numeric) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(n>=0 AND d>0,'invalid rounding input');
 RETURN div(2*n+d,2*d);
END $$;
CREATE FUNCTION tycoon.segment_quote(d jsonb,paid numeric) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE b numeric; days numeric; month_days numeric; productivity numeric; demand numeric; ratio numeric; fixed_cost numeric; gross numeric; due numeric;
BEGIN
 PERFORM rpg.keys(d,ARRAY['base','days','month_days','productivity','demand','expense_ratio','fixed_expense'],ARRAY['base','days','month_days','productivity','demand','expense_ratio','fixed_expense']);
 b:=tycoon.minor(d->'base'); days:=tycoon.minor(d->'days'); month_days:=tycoon.minor(d->'month_days'); productivity:=tycoon.decimal(d->'productivity'); demand:=tycoon.decimal(d->'demand'); ratio:=tycoon.decimal(d->'expense_ratio'); fixed_cost:=tycoon.minor(d->'fixed_expense');
 PERFORM rpg.require(days<=month_days AND month_days BETWEEN 28 AND 31 AND paid>=0 AND scale(paid)=0,'invalid operating segment');
 gross:=tycoon.round_minor(b*days*productivity*demand,month_days);
 due:=greatest(0,tycoon.round_minor(gross*ratio,1)+fixed_cost-paid);
 RETURN jsonb_build_object('revenue',gross::text,'expense',(paid+due)::text,'due',due::text,'profit',(gross-paid-due)::text,'cash_delta',(gross-due)::text);
END $$;
CREATE FUNCTION tycoon.major(minor numeric,decimal_places integer) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT trunc(minor/power(10::numeric,decimal_places),decimal_places)::text
$$;

-- Private testing-only operating segment and monthly settlement slice.
CREATE TABLE tycoon.operating_segment(
 id uuid PRIMARY KEY REFERENCES rpg.records(id), company uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 customer uuid NOT NULL REFERENCES rpg_ledger.accounts(id), vendor uuid NOT NULL REFERENCES rpg_ledger.accounts(id),
 currency text NOT NULL REFERENCES tycoon.treasury(currency), start_date date NOT NULL, end_date date NOT NULL, month_start date NOT NULL,
 actor uuid NOT NULL REFERENCES rpg.entities(id), mandate_id uuid, quote jsonb NOT NULL, planned_minor numeric NOT NULL CHECK(planned_minor>=0),
 revenue_minor numeric NOT NULL CHECK(revenue_minor>=0), decimals integer NOT NULL CHECK(decimals BETWEEN 0 AND 18), operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 registration_tick bigint NOT NULL, authority_snapshot jsonb NOT NULL, rebate_eligible boolean NOT NULL,
 CHECK(start_date>=month_start AND end_date>start_date AND end_date<=(month_start+interval '1 month')::date)
);
CREATE INDEX segments_month ON tycoon.operating_segment(month_start,id);
CREATE INDEX segments_company ON tycoon.operating_segment(company,start_date,end_date);
CREATE TABLE tycoon.operating_payment(
 payment_id uuid PRIMARY KEY REFERENCES tycoon.finance(id),segment_id uuid NOT NULL REFERENCES tycoon.operating_segment(id),
 operation_id uuid NOT NULL REFERENCES rpg.operations(id)
);
CREATE INDEX operating_payment_segment ON tycoon.operating_payment(segment_id);
CREATE TABLE tycoon.month_close(
 month_start date PRIMARY KEY, id uuid UNIQUE NOT NULL, tick bigint UNIQUE NOT NULL,
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id), revision bigint NOT NULL, segment_count integer NOT NULL CHECK(segment_count>=0)
);
CREATE TABLE tycoon.month_line(
 segment_id uuid PRIMARY KEY REFERENCES tycoon.operating_segment(id),month_start date NOT NULL REFERENCES tycoon.month_close(month_start),
 revenue_minor numeric NOT NULL CHECK(revenue_minor>=0),paid_minor numeric NOT NULL CHECK(paid_minor>=0),
 due_minor numeric NOT NULL CHECK(due_minor>=0),gross_rebate_minor numeric NOT NULL CHECK(gross_rebate_minor IN(0,2*due_minor)),
 revenue_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),expense_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),
 authority_snapshot jsonb NOT NULL
);
CREATE INDEX month_line_month ON tycoon.month_line(month_start,segment_id);
CREATE TABLE tycoon.month_rebate(
 month_start date NOT NULL REFERENCES tycoon.month_close(month_start),currency text NOT NULL REFERENCES tycoon.treasury(currency),
 gross numeric NOT NULL CHECK(gross>=0),net numeric NOT NULL CHECK(net>=0),debt_before numeric NOT NULL CHECK(debt_before>=0),debt_after numeric NOT NULL CHECK(debt_after>=0),
 transfer_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),PRIMARY KEY(month_start,currency),CHECK((net=0)=(transfer_id IS NULL))
);

-- Accrued segment settlement, separate from month close; monthly reporting copies frozen lines.
CREATE TABLE tycoon.segment_close(
 segment_id uuid PRIMARY KEY REFERENCES tycoon.operating_segment(id),id uuid UNIQUE NOT NULL REFERENCES rpg.events(id),
 operation_id uuid UNIQUE NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 revenue_minor numeric NOT NULL CHECK(revenue_minor>=0),paid_minor numeric NOT NULL CHECK(paid_minor>=0),due_minor numeric NOT NULL CHECK(due_minor>=0),
 gross_rebate_minor numeric NOT NULL CHECK(gross_rebate_minor IN(0,2*due_minor)),revenue_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),expense_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),
 currency text NOT NULL REFERENCES tycoon.treasury(currency),gross numeric NOT NULL CHECK(gross>=0),net numeric NOT NULL CHECK(net>=0),debt_before numeric NOT NULL CHECK(debt_before>=0),debt_after numeric NOT NULL CHECK(debt_after>=0),
 rebate_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),authority_snapshot jsonb NOT NULL,evidence jsonb NOT NULL,
 CHECK((net=0)=(rebate_id IS NULL)),CHECK((revenue_minor=0)=(revenue_id IS NULL)),CHECK((due_minor=0)=(expense_id IS NULL))
);
CREATE INDEX segment_close_currency_rev ON tycoon.segment_close(currency,revision DESC);

-- Prospective, append-only split at a fictional day boundary. Original terms retained for verification.
CREATE TABLE tycoon.segment_amendment(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),segment_id uuid NOT NULL REFERENCES tycoon.operating_segment(id),
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 end_date date NOT NULL,quote jsonb NOT NULL,planned_minor numeric NOT NULL CHECK(planned_minor>=0),revenue_minor numeric NOT NULL CHECK(revenue_minor>=0),
 authority_snapshot jsonb NOT NULL,evidence jsonb NOT NULL,UNIQUE(segment_id,revision)
);
CREATE INDEX segment_amendment_history ON tycoon.segment_amendment(segment_id,revision DESC);
CREATE FUNCTION tycoon.segment_at(sid uuid,rev bigint) RETURNS tycoon.operating_segment LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s tycoon.operating_segment%ROWTYPE;a tycoon.segment_amendment%ROWTYPE;
BEGIN
 SELECT * INTO STRICT s FROM tycoon.operating_segment WHERE id=sid;
 SELECT * INTO a FROM tycoon.segment_amendment WHERE segment_id=sid AND revision<=rev ORDER BY revision DESC LIMIT 1;
 IF FOUND THEN s.end_date:=a.end_date;s.quote:=a.quote;s.planned_minor:=a.planned_minor;s.revenue_minor:=a.revenue_minor;END IF;
 RETURN s;
END $$;
CREATE FUNCTION tycoon.independent_management(p uuid,actor uuid,account uuid,ref uuid,rev bigint,action_value text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a rpg_ledger.accounts%ROWTYPE;rr rpg.records%ROWTYPE;
BEGIN
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=account;
 SELECT * INTO STRICT rr FROM rpg.records WHERE id=ref AND type='tycoon.independent_management' AND visibility='private' AND NOT archived AND revision<rev AND entity_id=actor;
 PERFORM rpg.require(actor<>p AND actor<>a.owner_id AND EXISTS(SELECT 1 FROM rpg.entities WHERE id=actor AND type='tycoon.actor' AND NOT archived) AND rr.data->>'organization'=a.owner_id::text AND rr.data->>'account'=account::text AND rr.data->'actions'?action_value AND NOT tycoon.control_at(a.owner_id,p,rev-1) AND tycoon.fraction_at(a.owner_id,p,rev-1)>0,'actual independent management and held minority investment required');
 PERFORM rpg.nonempty(rr.data->>'basis');
 RETURN jsonb_build_object('principal',p,'actor',actor,'independent',true,'management',to_jsonb(rr));
END $$;
CREATE FUNCTION tycoon.operating_authority(ctx jsonb,p uuid,actor uuid,account uuid,action_value text,ref uuid,eligible boolean) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
BEGIN
 IF eligible THEN RETURN tycoon.mandate_snapshot(ctx,p,actor,account,action_value,ref);END IF;
 RETURN tycoon.independent_management(p,actor,account,ref,(ctx->>'revision')::bigint,action_value);
END $$;
CREATE FUNCTION tycoon.segment_group_valid(s tycoon.operating_segment,p uuid,rev bigint) RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
 BEGIN
 RETURN (SELECT s.rebate_eligible=tycoon.control_at(a.owner_id,p,rev) AND (s.rebate_eligible OR tycoon.fraction_at(a.owner_id,p,rev)>0) AND NOT tycoon.control_at(b.owner_id,p,rev) AND NOT tycoon.control_at(c.owner_id,p,rev) AND a.owner_id<>b.owner_id AND a.owner_id<>c.owner_id
 FROM rpg_ledger.accounts a,rpg_ledger.accounts b,rpg_ledger.accounts c WHERE a.id=s.company AND b.id=s.customer AND c.id=s.vendor);
 END $$;

CREATE FUNCTION tycoon.amend_terms(sid uuid,v jsonb,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s tycoon.operating_segment%ROWTYPE;o tycoon.origin%ROWTYPE;boundary date;end_value date;q jsonb;terms jsonb;
BEGIN
 PERFORM rpg.keys(v,ARRAY['segment_id','end_date','actor','mandate','basis'],ARRAY['segment_id','end_date','actor','mandate','basis']);
 PERFORM rpg.nonempty(v->>'basis');PERFORM rpg.require(v->>'segment_id'=sid::text,'amendment source mismatch');
 s:=tycoon.segment_at(sid,rev-1);SELECT * INTO STRICT o FROM tycoon.origin;
 boundary:=tycoon.date_at(o.anchor,tycoon.day_index(o.anchor,t));end_value:=(v->>'end_date')::date;
 PERFORM rpg.require(v->>'end_date'=end_value::text AND t=tycoon.day_tick(o.anchor,tycoon.day_index(o.anchor,t)) AND end_value=greatest(boundary,s.start_date) AND end_value<s.end_date AND end_value>=s.start_date,'only prospective day-boundary shortening or cancellation permitted');
 -- Fixed committed costs remain due, and already paid expenses never disappear.
 q:=jsonb_set(s.quote,'{days}',to_jsonb((end_value-s.start_date)::text));terms:=tycoon.segment_quote(q,0);
 RETURN jsonb_build_object('end_date',end_value::text,'quote',q,'planned_minor',terms->>'expense','revenue_minor',terms->>'revenue');
END $$;
CREATE FUNCTION tycoon.amend_segment(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;s tycoon.operating_segment%ROWTYPE;o tycoon.origin%ROWTYPE;v jsonb;terms jsonb;auth jsonb;actor uuid;mid uuid;
 op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.amend_segment');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.segment_amendment_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;s:=tycoon.segment_at((v->>'segment_id')::uuid,rev-1);SELECT * INTO STRICT o FROM tycoon.origin;
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t AND NOT EXISTS(SELECT 1 FROM tycoon.month_close WHERE month_start=s.month_start) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close WHERE segment_id=s.id) AND tycoon.segment_group_valid(s,o.principal,rev-1),'actual open operating segment required');
 actor:=(v->>'actor')::uuid;mid:=nullif(v->>'mandate','')::uuid;
 auth:=tycoon.operating_authority(ctx,o.principal,actor,s.company,'tycoon.amend_segment',mid,s.rebate_eligible);
 terms:=tycoon.amend_terms(s.id,v,rev,t);
 INSERT INTO tycoon.segment_amendment VALUES(f.id,s.id,op,rev,t,(terms->>'end_date')::date,terms->'quote',(terms->>'planned_minor')::numeric,(terms->>'revenue_minor')::numeric,auth,v);
 RETURN jsonb_build_object('status','amended','segment_id',s.id,'end_date',terms->>'end_date','reserved',tycoon.reserved_balance(s.company)::text);
END $$;
CREATE FUNCTION tycoon.paid_minor(sid uuid,before_revision bigint DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT trunc(coalesce(sum((f.amount-coalesce((SELECT sum(r.amount) FROM tycoon.finance r WHERE r.original_id=f.id AND (before_revision IS NULL OR r.revision<before_revision)),0))*power(10::numeric,s.decimals)),0))
 FROM tycoon.operating_payment a JOIN tycoon.finance f ON f.id=a.payment_id JOIN tycoon.operating_segment s ON s.id=a.segment_id
 WHERE a.segment_id=sid AND (before_revision IS NULL OR f.revision<before_revision)
$$;
CREATE FUNCTION tycoon.reserved_balance(account uuid,exclude_segment uuid DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(sum(greatest(0,s.planned_minor-tycoon.paid_minor(s.id))/power(10::numeric,s.decimals)),0)
 FROM tycoon.operating_segment orig CROSS JOIN LATERAL tycoon.segment_at(orig.id,9223372036854775807) s WHERE orig.company=account AND orig.id IS DISTINCT FROM exclude_segment AND NOT EXISTS(SELECT 1 FROM tycoon.month_close c WHERE c.month_start=s.month_start) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close x WHERE x.segment_id=orig.id)
$$;
CREATE FUNCTION tycoon.available(account uuid,segment uuid DEFAULT NULL) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT tycoon.balance(account)-tycoon.reserved_balance(account,segment)
$$;
CREATE FUNCTION tycoon.validate_operating_payment(ctx jsonb,segment uuid,a uuid,b uuid,classification text) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s tycoon.operating_segment%ROWTYPE; o tycoon.origin%ROWTYPE; local_date date;
BEGIN
 IF segment IS NULL THEN RETURN; END IF;
 s:=tycoon.segment_at(segment,(ctx->>'revision')::bigint);
 SELECT * INTO STRICT o FROM tycoon.origin;
 local_date:=tycoon.date_at(o.anchor,tycoon.day_index(o.anchor,rpg.uint(ctx->'tick')));
 PERFORM rpg.require(s.company=a AND s.vendor=b AND tycoon.segment_group_valid(s,o.principal,(ctx->>'revision')::bigint-1) AND classification='external' AND s.start_date<=local_date AND local_date<s.end_date AND NOT EXISTS(SELECT 1 FROM tycoon.month_close c WHERE c.month_start=s.month_start) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close x WHERE x.segment_id=s.id),'payment outside operating segment');
END $$;
CREATE FUNCTION tycoon.register_segment(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE r rpg.records%ROWTYPE; v jsonb; o tycoon.origin%ROWTYPE; a rpg_ledger.accounts%ROWTYPE; b rpg_ledger.accounts%ROWTYPE; c rpg_ledger.accounts%ROWTYPE; tr tycoon.treasury%ROWTYPE; q jsonb; start_day date; end_day date; month_day date; next_month date; local_day date; actor uuid; mid uuid; auth jsonb; dp integer; quote jsonb; planned numeric; revenue numeric; eligible boolean;rev bigint:=(ctx->>'revision')::bigint;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.register_segment');
 PERFORM rpg.keys(d,ARRAY['segment_id'],ARRAY['segment_id']);
 r:=tycoon.private_record((d->>'segment_id')::uuid,'tycoon.operating_segment'); v:=r.data;
 PERFORM rpg.keys(v,ARRAY['company','customer','vendor','start_date','end_date','actor','mandate','quote','basis'],ARRAY['company','customer','vendor','start_date','end_date','actor','mandate','quote','basis']);
 PERFORM rpg.nonempty(v->>'basis');
 SELECT * INTO STRICT o FROM tycoon.origin;
 SELECT * INTO STRICT a FROM rpg_ledger.accounts WHERE id=(v->>'company')::uuid;
 SELECT * INTO STRICT b FROM rpg_ledger.accounts WHERE id=(v->>'customer')::uuid;
 SELECT * INTO STRICT c FROM rpg_ledger.accounts WHERE id=(v->>'vendor')::uuid;
 SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=a.denomination;
 SELECT (config#>'{modules,ledger,config,denominations}'->>a.denomination)::integer INTO STRICT dp FROM rpg.installation;
 start_day:=(v->>'start_date')::date; end_day:=(v->>'end_date')::date; month_day:=date_trunc('month',start_day)::date; next_month:=(month_day+interval '1 month')::date;
 local_day:=tycoon.date_at(o.anchor,tycoon.day_index(o.anchor,rpg.uint(ctx->'tick')));
 PERFORM rpg.require(v->>'start_date'=start_day::text AND v->>'end_date'=end_day::text AND start_day>=local_day AND end_day>start_day AND end_day<=next_month AND r.entity_id=a.owner_id AND a.owner_id<>o.principal AND (tycoon.control_at(a.owner_id,o.principal,rev-1) OR tycoon.fraction_at(a.owner_id,o.principal,rev-1)>0) AND a.owner_id<>b.owner_id AND a.owner_id<>c.owner_id AND a.nonnegative AND a.denomination=b.denomination AND a.denomination=c.denomination AND NOT tycoon.is_controlled(b.owner_id,o.principal) AND NOT tycoon.is_controlled(c.owner_id,o.principal) AND b.id<>c.id AND b.id<>tr.issuer AND c.id<>tr.issuer AND NOT EXISTS(SELECT 1 FROM tycoon.operating_segment orig CROSS JOIN LATERAL tycoon.segment_at(orig.id,(ctx->>'revision')::bigint) s WHERE orig.company=a.id AND s.start_date<end_day AND start_day<s.end_date AND s.start_date<s.end_date),'invalid or overlapping operating segment');
 quote:=v->'quote'; q:=tycoon.segment_quote(quote,0);
 PERFORM rpg.require(tycoon.minor(quote->'days')=end_day-start_day AND tycoon.minor(quote->'month_days')=next_month-month_day,'operating period day basis mismatch');
 planned:=(q->>'expense')::numeric; revenue:=(q->>'revenue')::numeric;
 PERFORM rpg.require(tycoon.available(a.id)>=planned/power(10::numeric,dp),'unfunded reserved operating expense');
 actor:=(v->>'actor')::uuid; mid:=nullif(v->>'mandate','')::uuid;
 eligible:=tycoon.control_at(a.owner_id,o.principal,rev-1);
 IF NOT eligible THEN PERFORM tycoon.guard(ctx,'tycoon.independent_operations');END IF;
 auth:=tycoon.operating_authority(ctx,o.principal,actor,a.id,'tycoon.register_segment',mid,eligible);
 INSERT INTO tycoon.operating_segment VALUES(r.id,a.id,b.id,c.id,a.denomination,start_day,end_day,month_day,actor,mid,quote,planned,revenue,dp,(ctx->>'request_id')::uuid,rpg.uint(ctx->'tick'),auth,eligible);
 RETURN jsonb_build_object('id',r.id,'reserved',tycoon.major(planned,dp),'currency',a.denomination);
END $$;
-- T-21: actual nonfungible whole-title exchange; unresolved agreed monetary basis is not a denial.
CREATE TABLE tycoon.barter(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),incoming_leg uuid UNIQUE NOT NULL REFERENCES rpg.events(id),
 operation_id uuid UNIQUE NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 principal uuid NOT NULL REFERENCES rpg.entities(id),counterparty uuid NOT NULL REFERENCES rpg.entities(id),
 outgoing_asset uuid NOT NULL REFERENCES rpg.entities(id),incoming_asset uuid NOT NULL REFERENCES rpg.entities(id),
 evidence jsonb NOT NULL,terms jsonb NOT NULL,CHECK(outgoing_asset<>incoming_asset),CHECK(principal<>counterparty)
);
CREATE TABLE tycoon.barter_basis(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),barter_id uuid UNIQUE NOT NULL REFERENCES tycoon.barter(id),
 operation_id uuid UNIQUE NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 currency text NOT NULL REFERENCES tycoon.treasury(currency),amount_minor numeric NOT NULL CHECK(amount_minor>0),gross numeric NOT NULL CHECK(gross>0),
 debt_before numeric NOT NULL CHECK(debt_before>=0),net numeric NOT NULL CHECK(net>=0),debt_after numeric NOT NULL CHECK(debt_after>=0),
 transfer_id uuid UNIQUE REFERENCES rpg_ledger.transfers(id),evidence jsonb NOT NULL,CHECK((net=0)=(transfer_id IS NULL))
);
CREATE INDEX barter_basis_currency ON tycoon.barter_basis(currency,revision DESC);

-- One debt authority across ordinary payments and closed monthly aggregate rebates.
CREATE OR REPLACE FUNCTION tycoon.debt(c text) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT x.debt_after FROM (
  SELECT f.debt_after,f.revision,f.seq FROM tycoon.finance f WHERE f.currency=c
  UNION ALL
  SELECT r.debt_after,m.revision,0::bigint FROM tycoon.month_rebate r JOIN tycoon.month_close m USING(month_start) WHERE r.currency=c
  UNION ALL SELECT x.debt_after,x.revision,0::bigint FROM tycoon.segment_close x WHERE x.currency=c
  UNION ALL SELECT x.debt_after,x.revision,0::bigint FROM tycoon.barter_basis x WHERE x.currency=c
 ) x ORDER BY x.revision DESC,x.seq DESC LIMIT 1),0)
$$;
CREATE FUNCTION tycoon.debt_before(c text,rev bigint,seq_value bigint DEFAULT 0) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT x.debt_after FROM (
  SELECT f.debt_after,f.revision,f.seq FROM tycoon.finance f WHERE f.currency=c AND (f.revision<rev OR (f.revision=rev AND f.seq<seq_value))
  UNION ALL
  SELECT r.debt_after,m.revision,0::bigint FROM tycoon.month_rebate r JOIN tycoon.month_close m USING(month_start) WHERE r.currency=c AND m.revision<rev
  UNION ALL SELECT x.debt_after,x.revision,0::bigint FROM tycoon.segment_close x WHERE x.currency=c AND x.revision<rev
  UNION ALL SELECT x.debt_after,x.revision,0::bigint FROM tycoon.barter_basis x WHERE x.currency=c AND x.revision<rev
 ) x ORDER BY x.revision DESC,x.seq DESC LIMIT 1),0)
$$;
CREATE FUNCTION tycoon.segment_close_terms(v jsonb,p uuid,rev bigint,t bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s tycoon.operating_segment%ROWTYPE;o tycoon.origin%ROWTYPE;boundary date;q jsonb;paid numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['segment_id','actor','mandate','basis'],ARRAY['segment_id','actor','mandate','basis']);PERFORM rpg.nonempty(v->>'basis');
 s:=tycoon.segment_at((v->>'segment_id')::uuid,rev-1);SELECT * INTO STRICT o FROM tycoon.origin;
 boundary:=tycoon.date_at(o.anchor,tycoon.day_index(o.anchor,t));
 PERFORM rpg.require(t=tycoon.day_tick(o.anchor,tycoon.day_index(o.anchor,t)) AND s.end_date<=boundary AND boundary<(s.month_start+interval '1 month')::date AND NOT EXISTS(SELECT 1 FROM tycoon.month_close mc WHERE mc.month_start=s.month_start AND mc.revision<rev) AND NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=s.id AND ec.revision<rev),'only completed or prospectively shortened current-month segment may settle early');
 PERFORM rpg.require(tycoon.segment_group_valid(s,p,rev-1),'historical operating basis required');
 paid:=tycoon.paid_minor(s.id,rev);q:=tycoon.segment_quote(s.quote,paid);
 RETURN q||jsonb_build_object('paid',paid::text,'currency',s.currency,'decimals',s.decimals,'segment',to_jsonb(s));
END $$;
CREATE FUNCTION tycoon.settle_segment(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;s tycoon.operating_segment%ROWTYPE;v jsonb;q jsonb;auth jsonb;tr tycoon.treasury%ROWTYPE;
 op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;t bigint:=rpg.uint(ctx->'tick');due numeric;paid numeric;g numeric;debt0 numeric;net numeric;debt1 numeric;ri uuid;ei uuid;bi uuid;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.settle_segment');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t AND jsonb_array_length((SELECT request->'effects' FROM rpg.operations WHERE id=op))=2,'dedicated zero-time accrued segment settlement required');
 SELECT principal INTO STRICT p FROM tycoon.authority;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.segment_close_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 v:=f.data;q:=tycoon.segment_close_terms(v,p,rev,t);s:=tycoon.segment_at((v->>'segment_id')::uuid,rev-1);
 auth:=tycoon.operating_authority(ctx,p,(v->>'actor')::uuid,s.company,'tycoon.settle_segment',nullif(v->>'mandate','')::uuid,s.rebate_eligible);
 paid:=(q->>'paid')::numeric;due:=(q->>'due')::numeric;
 PERFORM rpg.require(tycoon.balance(s.company)>=due/power(10::numeric,s.decimals),'accrued reserve unavailable');
 IF s.revenue_minor>0 THEN ri:=tycoon.transfer(ctx,s.id,'period-revenue',s.customer,s.company,tycoon.major(s.revenue_minor,s.decimals)::numeric);END IF;
 IF due>0 THEN ei:=tycoon.transfer(ctx,s.id,'period-expense',s.company,s.vendor,tycoon.major(due,s.decimals)::numeric);END IF;
 SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=s.currency;
 g:=tycoon.major(CASE WHEN s.rebate_eligible THEN 2*due ELSE 0 END,s.decimals)::numeric;debt0:=tycoon.debt_before(s.currency,rev);net:=greatest(0,g-debt0);debt1:=greatest(0,debt0-g);
 IF net>0 THEN bi:=tycoon.transfer(ctx,f.id,'early-rebate',tr.issuer,tr.beneficiary,net);END IF;
 INSERT INTO tycoon.segment_close VALUES(s.id,f.id,op,rev,t,s.revenue_minor,paid,due,CASE WHEN s.rebate_eligible THEN 2*due ELSE 0 END,ri,ei,s.currency,g,net,debt0,debt1,bi,auth,v);
 RETURN jsonb_build_object('status','settled','segment_id',s.id,'revenue_minor',s.revenue_minor::text,'due_minor',due::text,'rebate_cash',net::text);
END $$;
CREATE FUNCTION tycoon.segment_close_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;x tycoon.segment_close%ROWTYPE;f rpg.events%ROWTYPE;s tycoon.operating_segment%ROWTYPE;q jsonb;tr tycoon.treasury%ROWTYPE;tx rpg_ledger.transfers%ROWTYPE;auth jsonb;
BEGIN
 SELECT principal INTO p FROM tycoon.authority;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR x IN SELECT * FROM tycoon.segment_close WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=x.id AND type='tycoon.segment_close_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=x.tick;
  q:=tycoon.segment_close_terms(f.data,p,rev,x.tick);s:=tycoon.segment_at(x.segment_id,rev-1);
  PERFORM rpg.require(x.revision=rev AND x.evidence=f.data AND f.data->>'segment_id'=x.segment_id::text AND x.currency=s.currency AND x.revenue_minor=(q->>'revenue')::numeric AND x.paid_minor=(q->>'paid')::numeric AND x.due_minor=(q->>'due')::numeric AND x.gross_rebate_minor=CASE WHEN s.rebate_eligible THEN 2*x.due_minor ELSE 0 END AND x.gross=tycoon.major(x.gross_rebate_minor,s.decimals)::numeric AND x.debt_before=tycoon.debt_before(x.currency,rev) AND x.net=greatest(0,x.gross-x.debt_before) AND x.debt_after=greatest(0,x.debt_before-x.gross) AND jsonb_array_length(req->'effects')=2 AND x.authority_snapshot->>'principal'=p::text AND x.authority_snapshot->>'actor'=f.data->>'actor' AND (s.rebate_eligible OR x.authority_snapshot=tycoon.independent_management(p,(f.data->>'actor')::uuid,s.company,nullif(f.data->>'mandate','')::uuid,rev,'tycoon.settle_segment')),'early settlement evidence mismatch');
  IF x.revenue_minor>0 THEN
   SELECT * INTO STRICT tx FROM rpg_ledger.transfers WHERE id=x.revenue_id;
   PERFORM rpg.require(tx.operation_id=op AND tx.id=tycoon.id_for(s.id,'period-revenue') AND tx.debit=s.customer AND tx.credit=s.company AND tx.denomination=s.currency AND tx.amount*power(10::numeric,s.decimals)=x.revenue_minor,'early revenue mismatch');
  END IF;
  IF x.due_minor>0 THEN
   SELECT * INTO STRICT tx FROM rpg_ledger.transfers WHERE id=x.expense_id;
   PERFORM rpg.require(tx.operation_id=op AND tx.id=tycoon.id_for(s.id,'period-expense') AND tx.debit=s.company AND tx.credit=s.vendor AND tx.denomination=s.currency AND tx.amount*power(10::numeric,s.decimals)=x.due_minor,'early expense mismatch');
  END IF;
  IF x.net>0 THEN
   SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=x.currency;SELECT * INTO STRICT tx FROM rpg_ledger.transfers WHERE id=x.rebate_id;
   PERFORM rpg.require(tx.operation_id=op AND tx.id=tycoon.id_for(x.id,'early-rebate') AND tx.debit=tr.issuer AND tx.credit=tr.beneficiary AND tx.denomination=x.currency AND tx.amount=x.net,'early rebate mismatch');
  END IF;
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.segment_close WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.settle_segment'),'early settlement coverage');
 RETURN jsonb_build_object('status','ok','early',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(y) ORDER BY y.segment_id),'[]') FROM tycoon.segment_close y WHERE y.operation_id=op)));
END $$;

CREATE FUNCTION tycoon.period(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE o tycoon.origin%ROWTYPE; t bigint:=rpg.uint(ctx->'tick'); day_value date; month_value date; month_id uuid; op uuid:=(ctx->>'request_id')::uuid; rev bigint:=(ctx->>'revision')::bigint; s tycoon.operating_segment%ROWTYPE; line tycoon.month_line%ROWTYPE; auth jsonb; paid numeric; due numeric; revenue_id uuid; expense_id uuid; q jsonb; n integer; curr record; tr tycoon.treasury%ROWTYPE; g numeric; debt0 numeric; net numeric; debt1 numeric; rebate_id uuid; summary jsonb:='{}';early tycoon.segment_close%ROWTYPE;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.period'); PERFORM rpg.keys(d,'{}','{}');
 SELECT * INTO STRICT o FROM tycoon.origin;
 day_value:=tycoon.date_at(o.anchor,tycoon.day_index(o.anchor,t));
 month_value:=(day_value-interval '1 month')::date;
 PERFORM rpg.require(extract(day FROM day_value)=1 AND t=tycoon.day_tick(o.anchor,tycoon.day_index(o.anchor,t)) AND (SELECT tick FROM rpg.installation)=t AND NOT EXISTS(SELECT 1 FROM tycoon.month_close WHERE month_start=month_value) AND jsonb_array_length((SELECT request->'effects' FROM rpg.operations WHERE id=op))=1,'dedicated zero-time month close required');
 month_id:=tycoon.id_for(o.principal,'month:'||month_value);
 SELECT count(*) INTO n FROM tycoon.operating_segment WHERE month_start=month_value;
 INSERT INTO tycoon.month_close VALUES(month_value,month_id,t,op,rev,n);
 FOR s IN SELECT effective.* FROM tycoon.operating_segment orig CROSS JOIN LATERAL tycoon.segment_at(orig.id,rev) effective WHERE orig.month_start=month_value ORDER BY effective.start_date,effective.id LOOP
  SELECT * INTO early FROM tycoon.segment_close WHERE segment_id=s.id;
  IF FOUND THEN
   INSERT INTO tycoon.month_line VALUES(s.id,month_value,early.revenue_minor,early.paid_minor,early.due_minor,early.gross_rebate_minor,early.revenue_id,early.expense_id,early.authority_snapshot);
   CONTINUE;
  END IF;
  PERFORM rpg.require(tycoon.segment_group_valid(s,o.principal,rev-1),'operating control changed; resolve actual period');
  auth:=tycoon.operating_authority(ctx,o.principal,s.actor,s.company,'tycoon.period',s.mandate_id,s.rebate_eligible);
  paid:=tycoon.paid_minor(s.id,rev); q:=tycoon.segment_quote(s.quote,paid); due:=(q->>'due')::numeric; revenue_id:=NULL; expense_id:=NULL;
  PERFORM rpg.require(tycoon.balance(s.company)>=due/power(10::numeric,s.decimals),'operating reserve unavailable');
  IF s.revenue_minor>0 THEN revenue_id:=tycoon.transfer(ctx,s.id,'period-revenue',s.customer,s.company,tycoon.major(s.revenue_minor,s.decimals)::numeric); END IF;
  IF due>0 THEN expense_id:=tycoon.transfer(ctx,s.id,'period-expense',s.company,s.vendor,tycoon.major(due,s.decimals)::numeric); END IF;
  INSERT INTO tycoon.month_line VALUES(s.id,month_value,s.revenue_minor,paid,due,CASE WHEN s.rebate_eligible THEN 2*due ELSE 0 END,revenue_id,expense_id,auth);
 END LOOP;
 FOR curr IN SELECT seg.currency,seg.decimals,sum(ln.revenue_minor) AS revenue,sum(ln.paid_minor+ln.due_minor) AS expense,coalesce(sum(ln.gross_rebate_minor) FILTER(WHERE NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=ln.segment_id)),0) AS rebate FROM tycoon.month_line ln JOIN tycoon.operating_segment seg ON seg.id=ln.segment_id WHERE ln.month_start=month_value GROUP BY seg.currency,seg.decimals ORDER BY seg.currency LOOP
  SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=curr.currency;
  g:=tycoon.major(curr.rebate,curr.decimals)::numeric; debt0:=tycoon.debt_before(curr.currency,rev); net:=greatest(0,g-debt0); debt1:=greatest(0,debt0-g); rebate_id:=NULL;
  IF net>0 THEN rebate_id:=tycoon.transfer(ctx,month_id,'period-rebate:'||curr.currency,tr.issuer,tr.beneficiary,net); END IF;
  INSERT INTO tycoon.month_rebate VALUES(month_value,curr.currency,g,net,debt0,debt1,rebate_id);
  summary:=summary||jsonb_build_object(curr.currency,jsonb_build_object('revenue_minor',curr.revenue::text,'expense_minor',curr.expense::text,'profit_minor',(curr.revenue-curr.expense)::text,'rebate',g::text,'rebate_cash',net::text,'obligation',debt1::text));
 END LOOP;
 PERFORM tycoon.settle_operating_achievements(ctx,month_value);
 RETURN jsonb_build_object('month_id',month_id,'month',month_value::text,'segments',n,'currencies',summary);
END $$;
CREATE FUNCTION tycoon.period_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.month_close c JOIN tycoon.month_line l USING(month_start) WHERE c.operation_id=op AND tid IN(l.revenue_id,l.expense_id))
 OR EXISTS(SELECT 1 FROM tycoon.month_close c JOIN tycoon.month_rebate r USING(month_start) WHERE c.operation_id=op AND tid=r.transfer_id)
 OR EXISTS(SELECT 1 FROM tycoon.segment_close x WHERE x.operation_id=op AND tid IN(x.revenue_id,x.expense_id,x.rebate_id))
$$;
CREATE FUNCTION tycoon.period_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid; c tycoon.month_close%ROWTYPE; l tycoon.month_line%ROWTYPE; s tycoon.operating_segment%ROWTYPE; q jsonb; r tycoon.month_rebate%ROWTYPE; tr tycoon.treasury%ROWTYPE; expected numeric; t rpg_ledger.transfers%ROWTYPE; am tycoon.segment_amendment%ROWTYPE; fact rpg.events%ROWTYPE; req jsonb;early tycoon.segment_close%ROWTYPE;p uuid;rev bigint:=(ctx->>'revision')::bigint;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;SELECT principal INTO p FROM tycoon.authority;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(req->'effects') e JOIN rpg.records rr ON rr.id::text=e#>>'{args,id}' WHERE rr.type='tycoon.independent_management' AND e->>'action' IN('record.patch','record.archive')),'independent management evidence immutable');
 FOR am IN SELECT * FROM tycoon.segment_amendment WHERE operation_id=op LOOP
  SELECT * INTO STRICT fact FROM rpg.events WHERE id=am.id AND type='tycoon.segment_amendment_fact' AND visibility='private' AND operation_id=op AND revision=am.revision AND tick=am.tick;
  q:=tycoon.amend_terms(am.segment_id,fact.data,am.revision,am.tick);
  PERFORM rpg.require(am.revision=(ctx->>'revision')::bigint AND am.evidence=fact.data AND am.end_date::text=q->>'end_date' AND am.quote=q->'quote' AND am.planned_minor=(q->>'planned_minor')::numeric AND am.revenue_minor=(q->>'revenue_minor')::numeric AND am.authority_snapshot->>'actor'=fact.data->>'actor' AND (tycoon.segment_at(am.segment_id,am.revision-1)).rebate_eligible=coalesce(NOT (am.authority_snapshot->>'independent')::boolean,true),'prospective amendment evidence mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.operating_segment WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.register_segment'),'segment registration coverage');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.segment_amendment WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.amend_segment'),'amendment coverage mismatch');
 FOR s IN SELECT * FROM tycoon.operating_segment WHERE operation_id=op LOOP
  q:=tycoon.segment_quote(s.quote,0);
  PERFORM rpg.require(s.planned_minor=(q->>'expense')::numeric AND s.revenue_minor=(q->>'revenue')::numeric AND s.end_date-s.start_date=tycoon.minor(s.quote->'days') AND tycoon.segment_group_valid(s,p,rev-1) AND (s.rebate_eligible OR (req#>'{authorization,scopes}'?'tycoon.independent_operations' AND s.authority_snapshot=tycoon.independent_management(p,s.actor,s.company,s.mandate_id,rev,'tycoon.register_segment'))),'registered segment mismatch');
 END LOOP;
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.operating_payment a JOIN tycoon.finance f ON f.id=a.payment_id JOIN tycoon.operating_segment seg ON seg.id=a.segment_id WHERE a.operation_id=op AND (f.operation_id<>op OR f.kind<>'payment' OR f.debit<>seg.company OR f.credit<>seg.vendor OR f.currency<>seg.currency OR f.evidence#>>'{record,data,segment_id}' IS DISTINCT FROM seg.id::text)),'operating expense linkage mismatch');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM tycoon.finance f WHERE f.operation_id=op AND nullif(f.evidence#>>'{record,data,segment_id}','') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM tycoon.operating_payment a WHERE a.payment_id=f.id AND a.segment_id=(f.evidence#>>'{record,data,segment_id}')::uuid)),'missing operating payment link');
 FOR c IN SELECT * FROM tycoon.month_close WHERE operation_id=op LOOP
  PERFORM rpg.require(c.segment_count=(SELECT count(*) FROM tycoon.operating_segment WHERE month_start=c.month_start) AND c.segment_count=(SELECT count(*) FROM tycoon.month_line WHERE month_start=c.month_start),'month coverage mismatch');
  FOR l IN SELECT * FROM tycoon.month_line WHERE month_start=c.month_start LOOP
   s:=tycoon.segment_at(l.segment_id,c.revision); PERFORM rpg.require(s.month_start=c.month_start,'month segment mismatch');
   SELECT * INTO early FROM tycoon.segment_close WHERE segment_id=l.segment_id AND revision<c.revision;
   IF FOUND THEN
    PERFORM rpg.require(l.revenue_minor=early.revenue_minor AND l.paid_minor=early.paid_minor AND l.due_minor=early.due_minor AND l.gross_rebate_minor=early.gross_rebate_minor AND l.revenue_id IS NOT DISTINCT FROM early.revenue_id AND l.expense_id IS NOT DISTINCT FROM early.expense_id AND l.authority_snapshot=early.authority_snapshot,'frozen early line mismatch');
    CONTINUE;
   END IF;
   q:=tycoon.segment_quote(s.quote,tycoon.paid_minor(s.id,c.revision));
   PERFORM rpg.require(l.revenue_minor=(q->>'revenue')::numeric AND l.paid_minor=tycoon.paid_minor(s.id,c.revision) AND l.due_minor=(q->>'due')::numeric AND l.gross_rebate_minor=CASE WHEN s.rebate_eligible THEN 2*l.due_minor ELSE 0 END AND tycoon.segment_group_valid(s,p,c.revision-1) AND (s.rebate_eligible OR l.authority_snapshot=tycoon.independent_management(p,s.actor,s.company,s.mandate_id,c.revision,'tycoon.period')),'month quote mismatch');
   IF l.revenue_minor>0 THEN
    SELECT * INTO STRICT t FROM rpg_ledger.transfers WHERE id=l.revenue_id;
    PERFORM rpg.require(t.operation_id=op AND t.id=tycoon.id_for(s.id,'period-revenue') AND t.debit=s.customer AND t.credit=s.company AND t.denomination=s.currency AND t.amount*power(10::numeric,s.decimals)=l.revenue_minor,'period revenue mismatch');
   ELSE PERFORM rpg.require(l.revenue_id IS NULL,'unexpected revenue'); END IF;
   IF l.due_minor>0 THEN
    SELECT * INTO STRICT t FROM rpg_ledger.transfers WHERE id=l.expense_id;
    PERFORM rpg.require(t.operation_id=op AND t.id=tycoon.id_for(s.id,'period-expense') AND t.debit=s.company AND t.credit=s.vendor AND t.denomination=s.currency AND t.amount*power(10::numeric,s.decimals)=l.due_minor,'period expense mismatch');
   ELSE PERFORM rpg.require(l.expense_id IS NULL,'unexpected expense'); END IF;
  END LOOP;
  PERFORM rpg.require((SELECT count(*) FROM tycoon.month_rebate WHERE month_start=c.month_start)=(SELECT count(DISTINCT seg.currency) FROM tycoon.month_line ln JOIN tycoon.operating_segment seg ON seg.id=ln.segment_id WHERE ln.month_start=c.month_start),'period currency coverage mismatch');
  FOR r IN SELECT * FROM tycoon.month_rebate WHERE month_start=c.month_start LOOP
   SELECT coalesce(sum(ln.gross_rebate_minor/power(10::numeric,seg.decimals)) FILTER(WHERE NOT EXISTS(SELECT 1 FROM tycoon.segment_close ec WHERE ec.segment_id=ln.segment_id)),0) INTO expected FROM tycoon.month_line ln JOIN tycoon.operating_segment seg ON seg.id=ln.segment_id WHERE ln.month_start=c.month_start AND seg.currency=r.currency;
   PERFORM rpg.require(r.gross=expected AND r.debt_before=tycoon.debt_before(r.currency,c.revision) AND r.net=greatest(0,r.gross-r.debt_before) AND r.debt_after=greatest(0,r.debt_before-r.gross),'period rebate mismatch');
   IF r.net>0 THEN
    SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency=r.currency;
    SELECT * INTO STRICT t FROM rpg_ledger.transfers WHERE id=r.transfer_id;
    PERFORM rpg.require(t.operation_id=op AND t.id=tycoon.id_for(c.id,'period-rebate:'||r.currency) AND t.debit=tr.issuer AND t.credit=tr.beneficiary AND t.denomination=r.currency AND t.amount=r.net,'period system transfer mismatch');
   ELSE PERFORM rpg.require(r.transfer_id IS NULL,'unexpected period rebate'); END IF;
  END LOOP;
 END LOOP;
 RETURN jsonb_build_object('status','ok','amendments',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.segment_amendment x WHERE operation_id=op)),'segments',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.operating_segment x WHERE operation_id=op)),'links',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.payment_id),'[]') FROM tycoon.operating_payment x WHERE operation_id=op)),'close',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.month_close x WHERE operation_id=op)),'lines',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.segment_id),'[]') FROM tycoon.month_line x JOIN tycoon.month_close y USING(month_start) WHERE y.operation_id=op)),'rebates',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.currency),'[]') FROM tycoon.month_rebate x JOIN tycoon.month_close y USING(month_start) WHERE y.operation_id=op)));
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['operating_segment','operating_payment','month_close','month_line','month_rebate','segment_amendment','segment_close'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES
 ('tycoon.register_segment','tycoon','tycoon.register_segment(jsonb,jsonb)'),
 ('tycoon.period','tycoon','tycoon.period(jsonb,jsonb)'),('tycoon.amend_segment','tycoon','tycoon.amend_segment(jsonb,jsonb)'),('tycoon.settle_segment','tycoon','tycoon.settle_segment(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
