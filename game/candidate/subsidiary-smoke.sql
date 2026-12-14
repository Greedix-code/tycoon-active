-- T-21 NEW: actual nested corporate acquisitions, historical control and reconciled group valuation.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;
 corp uuid:=(SELECT owner_id FROM tycoon.control LIMIT 1);ca uuid;person uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');seller uuid;
 child uuid:=gen_random_uuid();grand uuid:=gen_random_uuid();cb uuid:=gen_random_uuid();gb uuid:=gen_random_uuid();pay uuid;fid uuid;v jsonb;q jsonb;r jsonb;effects jsonb;checks integer:=0;
 before_cash numeric;before_corp numeric;prior_rev bigint;root_fraction numeric;companies jsonb;assets jsonb;rates jsonb;calc jsonb;expected numeric;child_value numeric;grand_value numeric;root_base numeric;root_value numeric;expected_cash numeric;expected_controlled numeric;others numeric;other_controlled numeric;
 sc text[]:=ARRAY['record.create','event.emit','tycoon.payment','tycoon.exchange_subsidiary'];ps text[]:=ARRAY['record.create','event.emit','tycoon.payment'];sale_sc text[]:=ARRAY['event.emit','tycoon.exchange_subsidiary'];
BEGIN
 SELECT id INTO STRICT ca FROM rpg_ledger.accounts WHERE owner_id=corp AND denomination='CR';
 SELECT a.id INTO STRICT seller FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' AND a.nonnegative ORDER BY tycoon.balance(a.id) DESC LIMIT 1;
 root_fraction:=tycoon.fraction_at(corp,p,(SELECT revision FROM rpg.installation));
 PERFORM rpg.require(root_fraction>0.5 AND tycoon.is_controlled(corp,p),'actual controlled root required');
 effects:=jsonb_build_array(pg_temp.entity(child,'tycoon.organization'),pg_temp.entity(grand,'tycoon.organization'),pg_temp.account(cb,child,true),pg_temp.account(gb,grand,true),pg_temp.transfer(seller,cb,'20'),pg_temp.transfer(seller,gb,'10'));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),ARRAY['entity.create','ledger.account','ledger.transfer'],t));
 pay:=gen_random_uuid();fid:=gen_random_uuid();
 v:=jsonb_build_object('parent',corp,'child',child,'kind','purchase','fraction','0.8','debit',ca,'credit',seller,'amount','2','payment_id',pay,'actor',p,'mandate','','basis','synthetic actual independent subsidiary share purchase');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(fid,'tycoon.subsidiary_fact','tycoon.exchange_subsidiary',v,t),sc,t));checks:=checks+1;
 effects:=pg_temp.retime(pg_temp.payment_effects(pay,gen_random_uuid(),corp,p,'',ca,seller,'2','external'),t);
 before_cash:=tycoon.balance(person);before_corp:=tycoon.balance(ca);prior_rev:=(SELECT revision FROM rpg.installation);
 q:=pg_temp.time_req(effects||pg_temp.economic_fact(fid,'tycoon.subsidiary_fact','tycoon.exchange_subsidiary',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(ca)=before_corp-2 AND tycoon.balance(person)=before_cash+4 AND tycoon.is_controlled(child,p) AND tycoon.fraction_at(child,p,prior_rev)=0 AND tycoon.fraction_at(child,p,prior_rev+1)=root_fraction*0.8 AND rpg.commit(q)=r,'actual subsidiary purchase with parent funds and historical control');checks:=checks+1;
 pay:=gen_random_uuid();fid:=gen_random_uuid();v:=v||jsonb_build_object('parent',child,'child',grand,'debit',cb,'payment_id',pay);
 effects:=pg_temp.retime(pg_temp.payment_effects(pay,gen_random_uuid(),child,p,'',cb,seller,'2','external'),t);
 PERFORM pg_temp.checked(pg_temp.time_req(effects||pg_temp.economic_fact(fid,'tycoon.subsidiary_fact','tycoon.exchange_subsidiary',v,t),sc,t));
 PERFORM rpg.require(tycoon.is_controlled(grand,p) AND tycoon.fraction_at(grand,p,(SELECT revision FROM rpg.installation))=root_fraction*0.64 AND tycoon.balance(cb)=18,'multilevel legal control separate from effective economic share');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.control_change_fact','tycoon.change_control',jsonb_build_object('principal',p,'organization',grand,'ownership_fraction','1','control_basis','majority','basis','synthetic attempted direct control bypass'),t),ARRAY['event.emit','tycoon.change_control'],t));checks:=checks+1;
 -- Actual transfer inside controlled group is not rebate eligible.
 before_cash:=tycoon.balance(person);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),child,p,'',cb,gb,'1','internal'),t),ps,t));
 PERFORM rpg.require(tycoon.balance(cb)=17 AND tycoon.balance(gb)=11 AND tycoon.balance(person)=before_cash AND NOT(SELECT eligible FROM tycoon.finance ORDER BY seq DESC LIMIT 1),'internal subsidiary funding no rebate');checks:=checks+1;
 -- Independently supported standalone asset bases; no capitalized internal equity in the inputs.
 SELECT * INTO STRICT f FROM rpg.installation;
 SELECT coalesce(jsonb_agg(jsonb_build_object('organization',z.org,'productive_assets_cr',CASE WHEN z.org=corp THEN '1000' WHEN z.org=child THEN '200' WHEN z.org=grand THEN '100' ELSE '0' END,'monthly_profit_cr','0','multiple','3','external_liabilities_cr','0','basis','synthetic standalone productive assets exclude all equity claims and cash') ORDER BY z.org),'[]') INTO companies FROM tycoon.ownership_forest(p,f.revision) z;
 SELECT coalesce(jsonb_agg(jsonb_build_object('asset_id',z.asset_id,'value_cr','0','basis','synthetic independent zero resale basis') ORDER BY z.asset_id),'[]') INTO assets FROM (SELECT DISTINCT ON(s.asset_id) s.asset_id,s.to_owner FROM tycoon.title_step s WHERE s.revision<=f.revision ORDER BY s.asset_id,s.revision DESC) z WHERE z.to_owner=p;
 rates:=jsonb_build_array(jsonb_build_object('currency','VM','numerator','5','denominator','4','quote_key','synthetic actual current quote','basis','synthetic accessible quote'));
 v:=jsonb_build_object('principal',p,'scope','reconciled_ownership_forest','basis','synthetic full actual holdings; no duplicate internal assets or earnings','rates',rates,'companies',companies,'assets',assets,'other_assets','0','personal_liabilities','0');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||'{"scope":"reconciled_direct_no_internal_holdings"}',t),ARRAY['event.emit','tycoon.portfolio_settle'],t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v||jsonb_build_object('companies',(SELECT jsonb_agg(x) FROM jsonb_array_elements(companies) x WHERE x->>'organization'<>grand::text)),t),ARRAY['event.emit','tycoon.portfolio_settle'],t));checks:=checks+1;
 root_base:=tycoon.balance(ca)+1000;grand_value:=111;child_value:=217+0.8*grand_value;root_value:=root_base+0.8*child_value;
 SELECT coalesce(sum(z.share*greatest(0,tycoon.owner_cash_cr(z.org,f.revision,jsonb_build_object('VM',rates->0)))),0),coalesce(sum(CASE WHEN z.controlled THEN greatest(0,tycoon.owner_cash_cr(z.org,f.revision,jsonb_build_object('VM',rates->0))) ELSE 0 END),0),coalesce(sum(CASE WHEN z.controlled THEN tycoon.owner_cash_cr(z.org,f.revision,jsonb_build_object('VM',rates->0)) ELSE 0 END),0) INTO others,other_controlled,expected_cash FROM tycoon.ownership_forest(p,f.revision) z WHERE z.org NOT IN(corp,child,grand);
 expected:=round(tycoon.owner_cash_cr(p,f.revision,jsonb_build_object('VM',rates->0))+root_fraction*root_value+others-tycoon.debt('CR')-round(tycoon.debt('VM')*1.25,2),2);
 expected_controlled:=root_base+217+111+other_controlled;expected_cash:=expected_cash+tycoon.balance(ca)+28;
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.portfolio_fact','tycoon.portfolio_settle',v,t),ARRAY['event.emit','tycoon.portfolio_settle'],t);r:=pg_temp.checked(q);
 SELECT * INTO STRICT f FROM rpg.installation;calc:=tycoon.read_portfolio(f.id,f.revision,f.context_epoch,f.config_digest)->'report';
 PERFORM rpg.require((calc->>'personal_net_worth')::numeric=expected AND (calc->>'controlled_company_value')::numeric=expected_controlled AND (calc->>'controlled_company_cash_equivalent')::numeric=expected_cash AND rpg.commit(q)=r,'bottom-up root equity, consolidated assets/cash counted once and exact replay');checks:=checks+1;
 -- Actual paid sale reduces the chain without retroactively changing control or issuing sale rebates.
 prior_rev:=f.revision;before_cash:=tycoon.balance(person);before_corp:=tycoon.balance(ca);
 v:=jsonb_build_object('parent',corp,'child',child,'kind','sale','fraction','0.4','debit',seller,'credit',ca,'amount','2','payment_id','','actor',p,'mandate','','basis','synthetic independent buyer for partial subsidiary sale');
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.subsidiary_fact','tycoon.exchange_subsidiary',v,t),sale_sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(NOT tycoon.is_controlled(child,p) AND NOT tycoon.is_controlled(grand,p) AND tycoon.control_at(grand,p,prior_rev) AND tycoon.fraction_at(grand,p,prior_rev+1)=root_fraction*0.32 AND tycoon.balance(ca)=before_corp+2 AND tycoon.balance(person)=before_cash AND rpg.commit(q)=r,'actual partial sale loses downstream control, preserves historical eligibility, no rebate');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),child,p,'',cb,seller,'1','external'),t),ps,t));checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.subsidiary_step','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.exchange_subsidiary(jsonb,jsonb)','EXECUTE'),'private subsidiary authority');checks:=checks+1;
 RAISE NOTICE 'candidate subsidiary checks=% passed; two actual nested acquisitions and one disposal; consolidated report bytes=%',checks,octet_length(calc::text);
END $$;
