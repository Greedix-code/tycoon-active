-- Phase 9G: supported direct-holding valuation and cumulative financial milestones.
-- Supported current-revision reconciliation may finish a compatible zero-time financial operation; no fabricated value or automatic FX quote.
CREATE TABLE tycoon.portfolio_review(
 id uuid PRIMARY KEY REFERENCES rpg.events(id),operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL UNIQUE,tick bigint NOT NULL,
 principal uuid NOT NULL REFERENCES rpg.entities(id),input jsonb NOT NULL,calculated jsonb NOT NULL
);
CREATE TABLE tycoon.financial_achievement(
 id uuid PRIMARY KEY,principal uuid NOT NULL REFERENCES rpg.entities(id),family text NOT NULL CHECK(family IN ('W','B')),
 threshold numeric NOT NULL CHECK(threshold>0),classification integer NOT NULL CHECK(classification BETWEEN 1 AND 6),ap numeric NOT NULL CHECK(ap>0),
 review_id uuid REFERENCES tycoon.portfolio_review(id),month_start date REFERENCES tycoon.month_close(month_start),operation_id uuid NOT NULL REFERENCES rpg.operations(id),revision bigint NOT NULL,tick bigint NOT NULL,
 CHECK((review_id IS NULL)<>(month_start IS NULL)),CHECK(month_start IS NULL OR family='B'),UNIQUE(principal,family,threshold)
);
CREATE INDEX financial_achievement_op ON tycoon.financial_achievement(operation_id);
CREATE INDEX financial_achievement_revision ON tycoon.financial_achievement(revision);
CREATE FUNCTION tycoon.signed_decimal(v jsonb) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(jsonb_typeof(v)='string' AND v#>>'{}'~'^-?(0|[1-9][0-9]*)(\.[0-9]+)?$' AND length(v#>>'{}')<=100,'invalid exact signed decimal');
 RETURN (v#>>'{}')::numeric;
END $$;
CREATE FUNCTION tycoon.cr_amount(amount numeric,currency_value text,rates jsonb) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE rate jsonb;num numeric;den numeric;
BEGIN
 IF amount=0 THEN RETURN 0;END IF;
 IF currency_value='CR' THEN RETURN amount;END IF;
 rate:=rates->currency_value;
 PERFORM rpg.require(rate IS NOT NULL,'actual current accessible conversion quote required; retain separate currency reporting');
 num:=tycoon.minor(rate->'numerator');den:=tycoon.minor(rate->'denominator');
 PERFORM rpg.require(num>0 AND den>0,'positive conversion quote');
 RETURN sign(amount)*tycoon.round_minor(abs(amount)*num*100,den)/100;
END $$;
CREATE FUNCTION tycoon.owner_cash_cr(owner_ref uuid,rev bigint,rates jsonb) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(sum(tycoon.cr_amount(b.amount,b.denomination,rates)),0)
 FROM (SELECT a.denomination,coalesce(sum(CASE WHEN tr.credit=a.id THEN tr.amount ELSE -tr.amount END),0) AS amount
 FROM rpg_ledger.accounts a LEFT JOIN rpg_ledger.transfers tr ON (tr.credit=a.id OR tr.debit=a.id) AND tr.revision<=rev
 WHERE a.owner_id=owner_ref GROUP BY a.denomination) b
$$;
CREATE FUNCTION tycoon.operating_count(p uuid,rev bigint) RETURNS bigint LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT count(DISTINCT a.owner_id) FROM tycoon.month_line l JOIN tycoon.month_close m USING(month_start)
 JOIN tycoon.operating_segment s ON s.id=l.segment_id JOIN rpg_ledger.accounts a ON a.id=s.company JOIN rpg.entities e ON e.id=a.owner_id
 WHERE m.revision<=rev AND m.month_start=(SELECT max(c.month_start) FROM tycoon.month_close c WHERE c.revision<=rev)
 AND s.rebate_eligible AND l.revenue_minor>0 AND l.revenue_id IS NOT NULL AND NOT e.archived AND tycoon.control_at(a.owner_id,p,rev)
$$;
CREATE FUNCTION tycoon.portfolio_value(v jsonb,p uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE item jsonb;k text;rates jsonb:='{}';org uuid;asset_ref uuid;actual_title tycoon.title_step%ROWTYPE;seen_org uuid[]:='{}';seen_asset uuid[]:='{}';
 personal_cash numeric;personal_assets numeric:=0;personal_debt numeric;system_debt numeric:=0;company_cash numeric;company_value numeric;share numeric;
 controlled_share numeric:=0;minority_share numeric:=0;controlled_value numeric:=0;controlled_cash numeric:=0;net_value numeric;
 expected_orgs bigint;expected_assets bigint;other_assets numeric;companies_count bigint;tr record;node record;standalone jsonb:='{}';values_map jsonb:='{}';child_value numeric;group_base numeric;root_value numeric;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','scope','basis','rates','companies','assets','other_assets','personal_liabilities'],ARRAY['principal','scope','basis','rates','companies','assets','other_assets','personal_liabilities']);
 PERFORM rpg.require(v->>'principal'=p::text AND v->>'scope' IN('reconciled_direct_no_internal_holdings','reconciled_ownership_forest') AND jsonb_typeof(v->'rates')='array' AND jsonb_typeof(v->'companies')='array' AND jsonb_typeof(v->'assets')='array','complete reviewed direct ownership scope required');
 PERFORM rpg.nonempty(v->>'basis');
 PERFORM rpg.require(v->>'scope'='reconciled_ownership_forest' OR NOT EXISTS(SELECT 1 FROM tycoon.ownership_forest(p,rev) z WHERE z.depth>0),'nested holdings require reconciled forest valuation');
 FOR item IN SELECT value FROM jsonb_array_elements(v->'rates') LOOP
  PERFORM rpg.keys(item,ARRAY['currency','numerator','denominator','quote_key','basis'],ARRAY['currency','numerator','denominator','quote_key','basis']);
  k:=item->>'currency';PERFORM rpg.nonempty(item->>'quote_key');PERFORM rpg.nonempty(item->>'basis');
  PERFORM rpg.require(k<>'CR' AND NOT(rates?k) AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency=k) AND tycoon.minor(item->'numerator')>0 AND tycoon.minor(item->'denominator')>0,'unique actual accessible quote required');
  rates:=rates||jsonb_build_object(k,item);
 END LOOP;
 personal_cash:=tycoon.owner_cash_cr(p,rev,rates);
 personal_debt:=tycoon.decimal(v->'personal_liabilities');other_assets:=tycoon.decimal(v->'other_assets');
 FOR tr IN SELECT currency FROM tycoon.treasury LOOP
  system_debt:=system_debt+tycoon.cr_amount(tycoon.debt_before(tr.currency,rev+1),tr.currency,rates);
 END LOOP;
 FOR item IN SELECT value FROM jsonb_array_elements(v->'assets') LOOP
  PERFORM rpg.keys(item,ARRAY['asset_id','value_cr','basis'],ARRAY['asset_id','value_cr','basis']);PERFORM rpg.nonempty(item->>'basis');
  asset_ref:=(item->>'asset_id')::uuid;actual_title:=tycoon.title_at(asset_ref,rev);
  PERFORM rpg.require(actual_title.id IS NOT NULL AND actual_title.to_owner=p AND NOT(asset_ref=ANY(seen_asset)),'unique actually owned personal asset required');
  seen_asset:=array_append(seen_asset,asset_ref);personal_assets:=personal_assets+tycoon.decimal(item->'value_cr');
 END LOOP;
 SELECT count(*) INTO expected_assets FROM (SELECT DISTINCT ON(s.asset_id) s.asset_id,s.to_owner FROM tycoon.title_step s WHERE s.revision<=rev ORDER BY s.asset_id,s.revision DESC) x WHERE x.to_owner=p;
 PERFORM rpg.require(expected_assets=cardinality(seen_asset),'unreconciled personal title valuations');
 FOR item IN SELECT value FROM jsonb_array_elements(v->'companies') LOOP
  PERFORM rpg.keys(item,ARRAY['organization','productive_assets_cr','monthly_profit_cr','multiple','external_liabilities_cr','basis'],ARRAY['organization','productive_assets_cr','monthly_profit_cr','multiple','external_liabilities_cr','basis']);
  PERFORM rpg.nonempty(item->>'basis');org:=(item->>'organization')::uuid;
  share:=tycoon.fraction_at(org,p,rev);
  PERFORM rpg.require(share>0 AND NOT(org=ANY(seen_org)) AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=org AND e.type='tycoon.organization' AND NOT archived),'unique actual direct equity holding required');
  seen_org:=array_append(seen_org,org);
  company_cash:=tycoon.owner_cash_cr(org,rev,rates);
  -- Independent productive assets exclude liquid balances and internal/equity claims; multiple applies only to sustainable operating earnings.
  company_value:=company_cash+tycoon.decimal(item->'productive_assets_cr')+12*tycoon.signed_decimal(item->'monthly_profit_cr')*tycoon.decimal(item->'multiple')-tycoon.decimal(item->'external_liabilities_cr');
  standalone:=standalone||jsonb_build_object(org::text,company_value::text);
  IF tycoon.control_at(org,p,rev) THEN controlled_cash:=controlled_cash+company_cash;END IF;
 END LOOP;
 SELECT count(*) INTO expected_orgs FROM tycoon.ownership_forest(p,rev);
 PERFORM rpg.require(expected_orgs=cardinality(seen_org),'unreconciled actual equity valuations');
 -- Compute bottom-up equity values (parent claims included once); group gross excludes controlled internal shares.
 FOR node IN SELECT * FROM tycoon.ownership_forest(p,rev) z ORDER BY z.depth DESC,z.org LOOP
  SELECT coalesce(sum(x.edge_fraction*(values_map->>x.org::text)::numeric),0) INTO child_value FROM tycoon.ownership_forest(p,rev) x WHERE x.parent=node.org;
  root_value:=greatest(0,(standalone->>node.org::text)::numeric+child_value);
  values_map:=values_map||jsonb_build_object(node.org::text,root_value::text);
  IF node.depth=0 THEN
   IF node.controlled THEN controlled_share:=controlled_share+node.share*root_value;
   ELSE minority_share:=minority_share+node.share*root_value;END IF;
  END IF;
  IF node.controlled THEN
   SELECT coalesce(sum(x.edge_fraction*(values_map->>x.org::text)::numeric),0) INTO child_value FROM tycoon.ownership_forest(p,rev) x WHERE x.parent=node.org AND NOT x.controlled;
   controlled_value:=controlled_value+greatest(0,(standalone->>node.org::text)::numeric+child_value);
  END IF;
 END LOOP;
 net_value:=round(personal_cash+personal_assets+other_assets+controlled_share+minority_share-personal_debt-system_debt,2);
 companies_count:=tycoon.operating_count(p,rev);
 RETURN jsonb_build_object('currency','CR','personal_cash_equivalent',round(personal_cash,2)::text,'personal_assets',round(personal_assets+other_assets,2)::text,
 'personal_liabilities',round(personal_debt+system_debt,2)::text,'controlled_company_value',round(controlled_value,2)::text,'controlled_company_cash_equivalent',round(controlled_cash,2)::text,
 'controlled_equity_value',round(controlled_share,2)::text,'minority_equity_value',round(minority_share,2)::text,'personal_net_worth',net_value::text,'operating_controlled_enterprises',companies_count::text);
END $$;
CREATE FUNCTION tycoon.financial_thresholds(family_value text,value numeric) RETURNS TABLE(threshold numeric,classification integer) LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE n numeric;rank_value integer;
BEGIN
 PERFORM rpg.require(family_value IN('W','B'),'unknown financial achievement family');
 n:=CASE family_value WHEN 'W' THEN 1000000 ELSE 1 END;rank_value:=CASE family_value WHEN 'W' THEN 1 ELSE 2 END;
 WHILE n<=value LOOP threshold:=n;classification:=least(6,rank_value);RETURN NEXT;n:=n*10;rank_value:=rank_value+1;END LOOP;
END $$;
CREATE FUNCTION tycoon.settle_financial_terms(ctx jsonb,p uuid,family_value text,amount numeric,review_ref uuid,month_ref date) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE term record;terms jsonb;ref uuid;idx integer;rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 FOR term IN SELECT * FROM tycoon.financial_thresholds(family_value,amount) LOOP
  IF EXISTS(SELECT 1 FROM tycoon.financial_achievement x WHERE x.principal=p AND x.family=family_value AND x.threshold=term.threshold) THEN CONTINUE;END IF;
  terms:=tycoon.achievement_terms(term.classification+2);ref:=tycoon.id_for(p,'financial:'||family_value||':'||term.threshold::text);
  INSERT INTO tycoon.financial_achievement VALUES(ref,p,family_value,term.threshold,term.classification,(terms->>'ap')::numeric,review_ref,month_ref,op,rev,t);
  FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.issue(ctx,p,'financial_achievement',ref,idx,terms->>'class');END LOOP;
 END LOOP;
END $$;
CREATE FUNCTION tycoon.settle_operating_achievements(ctx jsonb,month_ref date) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE p uuid;rev bigint:=(ctx->>'revision')::bigint;
BEGIN
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.month_close m WHERE m.month_start=month_ref AND m.operation_id=(ctx->>'request_id')::uuid AND m.revision=rev),'actual closed operating period required');
 PERFORM tycoon.settle_financial_terms(ctx,p,'B',tycoon.operating_count(p,rev),NULL,month_ref);
 PERFORM tycoon.settle_evolution(ctx,p);
END $$;
CREATE FUNCTION tycoon.portfolio_settle(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;p uuid;v jsonb;outcome jsonb;family_value text;amount numeric;term record;terms jsonb;ref uuid;idx integer;
 rev bigint:=(ctx->>'revision')::bigint;op uuid:=(ctx->>'request_id')::uuid;t bigint:=rpg.uint(ctx->'tick');
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.portfolio_settle');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 SELECT principal INTO STRICT p FROM tycoon.progress_origin;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.portfolio_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=t;
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=t,'financial reconciliation requires the current zero-time boundary');
 v:=f.data;outcome:=tycoon.portfolio_value(v,p,rev);
 INSERT INTO tycoon.portfolio_review VALUES(f.id,op,rev,t,p,v,outcome);
 FOREACH family_value IN ARRAY ARRAY['W','B'] LOOP
  amount:=CASE family_value WHEN 'W' THEN (outcome->>'personal_net_worth')::numeric ELSE (outcome->>'operating_controlled_enterprises')::numeric END;
  PERFORM tycoon.settle_financial_terms(ctx,p,family_value,amount,f.id,NULL);
 END LOOP;
 PERFORM tycoon.settle_evolution(ctx,p);
 RETURN jsonb_build_object('status','reconciled','report',outcome);
END $$;
CREATE OR REPLACE FUNCTION tycoon.ap_total(through_revision bigint) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT coalesce((SELECT sum(ap) FROM tycoon.mastery_achievement WHERE revision<=through_revision),0)+coalesce((SELECT sum(ap) FROM tycoon.milestone_achievement WHERE revision<=through_revision),0)+coalesce((SELECT sum(ap) FROM tycoon.financial_achievement WHERE revision<=through_revision),0)
$$;
CREATE FUNCTION tycoon.financial_credit_count(op uuid) RETURNS integer LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT count(*)::integer FROM tycoon.entitlement WHERE operation_id=op AND source_kind='financial_achievement'
$$;
CREATE FUNCTION tycoon.portfolio_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;p uuid;req jsonb;r tycoon.portfolio_review%ROWTYPE;a tycoon.financial_achievement%ROWTYPE;f rpg.events%ROWTYPE;
 family_value text;amount numeric;term record;terms jsonb;expected integer:=0;n integer:=0;idx integer;month_row tycoon.month_close%ROWTYPE;
BEGIN
 SELECT principal INTO p FROM tycoon.progress_origin;SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR r IN SELECT * FROM tycoon.portfolio_review WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=r.id AND type='tycoon.portfolio_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=r.tick;
  PERFORM rpg.require(r.revision=rev AND r.principal=p AND r.input=f.data AND r.calculated=tycoon.portfolio_value(f.data,p,rev) AND jsonb_array_length(req->'effects')>=2 AND req->'effects'->-2->>'action'='event.emit' AND (req->'effects'->-2)#>>'{args,id}'=r.id::text AND req->'effects'->-1->>'action'='tycoon.portfolio_settle' AND (req->'effects'->-1)#>>'{args,fact_id}'=r.id::text AND NOT EXISTS(SELECT 1 FROM tycoon.month_close m WHERE m.operation_id=op),'portfolio calculation or final reconciliation pair mismatch');
  FOREACH family_value IN ARRAY ARRAY['W','B'] LOOP
   amount:=CASE family_value WHEN 'W' THEN (r.calculated->>'personal_net_worth')::numeric ELSE (r.calculated->>'operating_controlled_enterprises')::numeric END;
   FOR term IN SELECT * FROM tycoon.financial_thresholds(family_value,amount) LOOP
    IF EXISTS(SELECT 1 FROM tycoon.financial_achievement x WHERE x.principal=p AND x.family=family_value AND x.threshold=term.threshold AND x.revision<rev) THEN CONTINUE;END IF;
    SELECT * INTO STRICT a FROM tycoon.financial_achievement x WHERE x.principal=p AND x.family=family_value AND x.threshold=term.threshold AND x.operation_id=op;
    terms:=tycoon.achievement_terms(term.classification+2);
    PERFORM rpg.require(a.id=tycoon.id_for(p,'financial:'||family_value||':'||term.threshold::text) AND a.revision=rev AND a.review_id=r.id AND a.month_start IS NULL AND a.tick=r.tick AND a.classification=term.classification AND a.ap=(terms->>'ap')::numeric,'financial achievement identity/AP mismatch');
    n:=n+1;FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'financial_achievement',a.id,idx,terms->>'class',r.tick);expected:=expected+1;END LOOP;
   END LOOP;
  END LOOP;
 END LOOP;
 FOR month_row IN SELECT * FROM tycoon.month_close WHERE operation_id=op LOOP
  PERFORM rpg.require(month_row.revision=rev,'operating award month revision mismatch');
  FOR term IN SELECT * FROM tycoon.financial_thresholds('B',tycoon.operating_count(p,rev)) LOOP
   IF EXISTS(SELECT 1 FROM tycoon.financial_achievement x WHERE x.principal=p AND x.family='B' AND x.threshold=term.threshold AND x.revision<rev) THEN CONTINUE;END IF;
   SELECT * INTO STRICT a FROM tycoon.financial_achievement x WHERE x.principal=p AND x.family='B' AND x.threshold=term.threshold AND x.operation_id=op;
   terms:=tycoon.achievement_terms(term.classification+2);
   PERFORM rpg.require(a.id=tycoon.id_for(p,'financial:B:'||term.threshold::text) AND a.revision=rev AND a.review_id IS NULL AND a.month_start=month_row.month_start AND a.tick=month_row.tick AND a.classification=term.classification AND a.ap=(terms->>'ap')::numeric,'operating first attainment mismatch');
   n:=n+1;FOR idx IN 1..(terms->>'credits')::integer LOOP PERFORM tycoon.check_credit(op,p,'financial_achievement',a.id,idx,terms->>'class',a.tick);expected:=expected+1;END LOOP;
  END LOOP;
 END LOOP;
 PERFORM rpg.require(expected=tycoon.financial_credit_count(op) AND n=(SELECT count(*) FROM tycoon.financial_achievement WHERE operation_id=op) AND (SELECT count(*) FROM tycoon.portfolio_review WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.portfolio_settle'),'financial milestone coverage mismatch');
 RETURN jsonb_build_object('status','ok','reviews',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.portfolio_review x WHERE x.operation_id=op)),'achievements',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM tycoon.financial_achievement x WHERE x.operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_portfolio(i uuid,rev bigint,epoch bigint,cfg text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;r tycoon.portfolio_review%ROWTYPE;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);
 SELECT * INTO r FROM tycoon.portfolio_review ORDER BY revision DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('revision',f.revision::text,'status','unreconciled');END IF;
 RETURN jsonb_build_object('revision',f.revision::text,'status',CASE WHEN r.revision=rev THEN 'reconciled' ELSE 'historical' END,'as_of_revision',r.revision::text,'as_of_tick',r.tick::text,'report',r.calculated);
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['portfolio_review','financial_achievement'] LOOP
  EXECUTE format('ALTER TABLE tycoon.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
END $$;
INSERT INTO rpg.handlers VALUES ('tycoon.portfolio_settle','tycoon','tycoon.portfolio_settle(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
