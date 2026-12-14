-- Synthetic reconciled direct portfolio: actual balances, exact ownership share, independently attested valuations.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;
 person uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');vm uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='VM');
 org uuid:=(SELECT organization FROM tycoon.equity_step WHERE kind='sale' LIMIT 1);
 corp uuid:=(SELECT owner_id FROM tycoon.control LIMIT 1);
 rev bigint;v jsonb;q jsonb;r jsonb;companies jsonb;assets jsonb;rates jsonb;report jsonb;calc jsonb;expected numeric;old_ap numeric;old_count bigint;checks integer:=0;
 sc text[]:=ARRAY['event.emit','tycoon.portfolio_settle'];
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation;rev:=f.revision;
 PERFORM rpg.require(tycoon.read_portfolio(f.id,rev,f.context_epoch,f.config_digest)->>'status'='unreconciled','no fabricated valuation before reconciliation');checks:=checks+1;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.financial_achievement a JOIN tycoon.month_close m ON m.month_start=a.month_start AND m.operation_id=a.operation_id WHERE a.family='B' AND a.threshold=1 AND a.review_id IS NULL AND a.ap=3),'actual operating threshold settled at month close without valuation');checks:=checks+1;
 SELECT coalesce(jsonb_agg(jsonb_build_object('organization',e.id,'productive_assets_cr',CASE WHEN e.id=corp THEN '15000000' ELSE '1000' END,'monthly_profit_cr',CASE WHEN e.id=corp THEN '100000' ELSE '-10' END,'multiple','3','external_liabilities_cr','100','basis','independent synthetic reconciled productive assets exclude cash/internal holdings; actual sustainable earnings and liabilities') ORDER BY e.id),'[]') INTO companies
 FROM rpg.entities e WHERE e.type='tycoon.organization' AND tycoon.fraction_at(e.id,p,rev)>0;
 SELECT coalesce(jsonb_agg(jsonb_build_object('asset_id',x.asset_id,'value_cr','100','basis','independent synthetic personal asset valuation') ORDER BY x.asset_id),'[]') INTO assets
 FROM (SELECT DISTINCT ON(s.asset_id) s.asset_id,s.to_owner FROM tycoon.title_step s WHERE s.revision<=rev ORDER BY s.asset_id,s.revision DESC) x WHERE x.to_owner=p;
 rates:=jsonb_build_array(jsonb_build_object('currency','VM','numerator','5','denominator','4','quote_key','synthetic actual accessible valuation quote','basis','independent synthetic currently executable market quote'));
 v:=jsonb_build_object('principal',p,'scope','reconciled_direct_no_internal_holdings','basis','synthetic fully reconciled direct holdings and actual liabilities, excluding internal/equity claims and unsupported estimates','rates',rates,'companies',companies,'assets',assets,'other_assets','0','personal_liabilities','20');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||'{"rates":[]}',t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||'{"companies":[]}',t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||jsonb_build_object('companies',companies||jsonb_build_array(companies->0)),t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||'{"scope":"unknown internal holdings"}',t),sc,t));checks:=checks+1;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.portfolio_review)=0 AND (SELECT count(*) FROM tycoon.financial_achievement WHERE family='W')=0,'no failed reconciliation side effects');checks:=checks+1;
 -- Independent expected computation for fixture: no corporate liquid is added again to personal net worth.
 SELECT coalesce(sum(tycoon.balance(a.id)),0) INTO expected FROM rpg_ledger.accounts a WHERE a.owner_id=corp AND a.denomination='CR';
 expected:=0.75*(expected+15000000+12*100000*3-100);
 SELECT expected+0.4*greatest(0,coalesce(sum(tycoon.balance(a.id)),0)+1000-12*10*3-100) INTO expected FROM rpg_ledger.accounts a WHERE a.owner_id=org AND a.denomination='CR';
 expected:=round(expected+tycoon.balance(person)+round(tycoon.balance(vm)*1.25,2)+jsonb_array_length(assets)*100-20-tycoon.debt('CR')-round(tycoon.debt('VM')*1.25,2),2);
 -- Any genuine organization reward holding is a distinct actual equity; add its independent fixture valuation.
 SELECT expected+coalesce(sum(tycoon.fraction_at(e.id,p,rev)*greatest(0,1000-12*10*3-100)),0) INTO expected
 FROM rpg.entities e WHERE e.type='tycoon.organization' AND e.id NOT IN(org,corp) AND tycoon.fraction_at(e.id,p,rev)>0;
 old_ap:=tycoon.ap_total(rev);
 -- T-21: award first attainment in the same financial operation using actual supported inputs.
 DECLARE seller uuid;pay uuid:=gen_random_uuid();valuation uuid:=gen_random_uuid();purchase jsonb;review_effects jsonb;before_cash numeric;before_debt numeric;before_revision bigint;
 BEGIN
  SELECT a.id INTO STRICT seller FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' LIMIT 1;
  before_cash:=tycoon.balance(person);before_debt:=tycoon.debt('CR');before_revision:=(SELECT revision FROM rpg.installation);
  purchase:=pg_temp.retime(pg_temp.payment_effects(pay,gen_random_uuid(),p,p,'',person,seller,'1','external'),t);
  review_effects:=pg_temp.economic_fact(valuation,'tycoon.portfolio_fact','tycoon.portfolio_settle',v,t);
  PERFORM pg_temp.reject(pg_temp.time_req(review_effects||purchase,sc||ARRAY['record.create','tycoon.payment'],t));
  PERFORM rpg.require(tycoon.balance(person)=before_cash AND NOT EXISTS(SELECT 1 FROM tycoon.portfolio_review WHERE id=valuation),'late mutation rejected and rolled back');
  q:=pg_temp.time_req(purchase||review_effects,sc||ARRAY['record.create','tycoon.payment'],t);
  r:=pg_temp.checked(q);
  PERFORM rpg.require((SELECT revision FROM rpg.installation)=before_revision+1 AND (SELECT tick FROM rpg.installation)=t AND tycoon.balance(person)=before_cash-1+greatest(0,2-before_debt) AND (SELECT (calculated->>'personal_net_worth')::numeric FROM tycoon.portfolio_review WHERE id=valuation)=expected+1 AND (SELECT count(*) FROM tycoon.financial_achievement WHERE review_id=valuation AND family='W' AND operation_id=(q->>'request_id')::uuid)=2 AND rpg.commit(q)=r,'actual purchase and first W attainment in one verified request');
  RAISE NOTICE 'T21 bundled wealth milestone checks=2 passed; actual purchase and exact first attainment in one zero-time request; receipt bytes=%',octet_length(r::text);
  RAISE EXCEPTION 'discard isolated bundled milestone fixture' USING ERRCODE='PZ021';
 EXCEPTION WHEN SQLSTATE 'PZ021' THEN NULL;
 END;
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v,t),sc,t);r:=pg_temp.checked(q);
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_portfolio(f.id,f.revision,f.context_epoch,f.config_digest);calc:=report->'report';
 PERFORM rpg.require(report->>'status'='reconciled' AND (calc->>'personal_net_worth')::numeric=expected AND (calc->>'controlled_company_cash_equivalent')::numeric=tycoon.balance((SELECT id FROM rpg_ledger.accounts WHERE owner_id=corp AND denomination='CR')) AND (calc->>'operating_controlled_enterprises')::bigint=1 AND rpg.commit(q)=r,'exact personal net worth, corporate cash not double counted and real operating count');checks:=checks+1;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.financial_achievement WHERE family='W')=2 AND (SELECT count(*) FROM tycoon.financial_achievement WHERE family='B')=1 AND (SELECT sum(ap) FROM tycoon.financial_achievement)=7 AND tycoon.ap_total(f.revision)=old_ap+4,'all actual crossed financial thresholds and common AP');checks:=checks+1;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.entitlement WHERE source_kind='financial_achievement')=7 AND NOT EXISTS(SELECT 1 FROM tycoon.financial_achievement WHERE family='B' AND threshold>1),'shell/minority excluded, exact financial credits');checks:=checks+1;
 old_count:=(SELECT count(*) FROM tycoon.financial_achievement);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v,t),sc,t));
 PERFORM rpg.require((SELECT count(*) FROM tycoon.financial_achievement)=old_count,'repeat review cannot farm milestones');checks:=checks+1;
 SELECT * INTO STRICT f FROM rpg.installation;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||'{"personal_liabilities":"999999999"}',t),sc,t));
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_portfolio(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require((report#>>'{report,personal_net_worth}')::numeric<0 AND (SELECT count(*) FROM tycoon.financial_achievement)=old_count,'loss/debt reflected, first achievements retained');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v,t),sc,t));
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_portfolio(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require((report#>>'{report,personal_net_worth}')::numeric=expected AND (SELECT count(*) FROM tycoon.financial_achievement)=old_count,'recovery no repeated achievements');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('entity.create',jsonb_build_object('id',gen_random_uuid(),'type','tycoon.organization','label','synthetic shell only','visibility','private'),t)),ARRAY['entity.create'],t));
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_portfolio(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require(report->>'status'='historical' AND (report->>'as_of_revision')::bigint<f.revision AND position('synthetic' in report::text)=0 AND position(org::text in report::text)=0 AND position(p::text in report::text)=0,'stale report labeled, private valuation evidence not disclosed');checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.portfolio_review','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.read_portfolio(uuid,bigint,bigint,text)','EXECUTE'),'portfolio private authority');checks:=checks+1;
 RAISE NOTICE 'candidate portfolio checks=% passed; supported valuation and financial thresholds; report bytes=%',checks,octet_length(report::text);
END $$;
