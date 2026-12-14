-- Synthetic direct share acquisition/disposal, no campaign state.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);
 person uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');dealer uuid;dcr uuid;org uuid:=gen_random_uuid();company uuid:=gen_random_uuid();
 pay_ref uuid;fact_ref uuid;v jsonb;q jsonb;r jsonb;effects jsonb;before_cash numeric;before_rev bigint;checks integer:=0;
 sc text[]:=ARRAY['record.create','event.emit','tycoon.payment','tycoon.exchange_equity'];
BEGIN
 SELECT a.id,a.owner_id INTO STRICT dcr,dealer FROM rpg_ledger.accounts a JOIN tycoon.fx_settlement x ON x.dealer_sell=a.id LIMIT 1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('entity.create',jsonb_build_object('id',org,'type','tycoon.organization','label','synthetic independent enterprise','visibility','private'),t),
 pg_temp.at_effect('ledger.account',jsonb_build_object('id',company,'owner_id',org,'denomination','CR','label','synthetic enterprise funds','nonnegative',true),t)),ARRAY['entity.create','ledger.account'],t));
 pay_ref:=gen_random_uuid();fact_ref:=gen_random_uuid();
 v:=jsonb_build_object('organization',org,'kind','purchase','fraction','0.25','debit',person,'credit',dcr,'amount','2','payment_id',pay_ref,'actor',p,'mandate','','basis','synthetic independent equity consideration');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(fact_ref,'tycoon.equity_fact','tycoon.exchange_equity',v,t),sc,t));checks:=checks+1;
 effects:=pg_temp.retime(pg_temp.payment_effects(pay_ref,gen_random_uuid(),p,p,'',person,dcr,'2','external'),t);
 before_cash:=tycoon.balance(person);
 PERFORM pg_temp.reject(pg_temp.time_req(effects||pg_temp.economic_fact(fact_ref,'tycoon.equity_fact','tycoon.exchange_equity',v||'{"fraction":"1.1"}',t),sc,t));checks:=checks+1;
 PERFORM rpg.require(tycoon.balance(person)=before_cash,'invalid share acquisition rolls back payment');checks:=checks+1;
 q:=pg_temp.time_req(effects||pg_temp.economic_fact(fact_ref,'tycoon.equity_fact','tycoon.exchange_equity',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.fraction_at(org,p,(SELECT revision FROM rpg.installation))=0.25 AND NOT tycoon.is_controlled(org,p) AND tycoon.balance(person)=before_cash+2 AND rpg.commit(q)=r,'minority acquisition actual rebate, no control');checks:=checks+1;
 before_rev:=(SELECT revision FROM rpg.installation);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),org,p,'',company,dcr,'1','external'),t),ARRAY['record.create','event.emit','tycoon.payment'],t));checks:=checks+1;
 pay_ref:=gen_random_uuid();fact_ref:=gen_random_uuid();v:=v||jsonb_build_object('fraction','0.75','payment_id',pay_ref);
 effects:=pg_temp.retime(pg_temp.payment_effects(pay_ref,gen_random_uuid(),p,p,'',person,dcr,'2','external'),t);
 q:=pg_temp.time_req(effects||pg_temp.economic_fact(fact_ref,'tycoon.equity_fact','tycoon.exchange_equity',v,t),sc,t);PERFORM pg_temp.checked(q);
 PERFORM rpg.require(tycoon.is_controlled(org,p) AND tycoon.fraction_at(org,p,before_rev)=0.25 AND NOT tycoon.control_at(org,p,before_rev) AND tycoon.fraction_at(org,p,(SELECT revision FROM rpg.installation))=0.75,'majority acquisition preserves historical minority');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.control_change_fact','tycoon.change_control',jsonb_build_object('principal',p,'organization',org,'ownership_fraction','1','control_basis','majority','basis','synthetic attempted equity bypass'),t),ARRAY['event.emit','tycoon.change_control'],t));checks:=checks+1;
 before_cash:=tycoon.balance(person);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',person,company,'3','internal'),t),ARRAY['record.create','event.emit','tycoon.payment'],t));
 PERFORM rpg.require(tycoon.balance(company)=3 AND tycoon.balance(person)=before_cash-3 AND NOT(SELECT eligible FROM tycoon.finance ORDER BY seq DESC LIMIT 1),'controlled funding is internal, no rebate');checks:=checks+1;
 before_rev:=(SELECT revision FROM rpg.installation);before_cash:=tycoon.balance(person);
 v:=jsonb_build_object('organization',org,'kind','sale','fraction','0.4','debit',dcr,'credit',person,'amount','2','payment_id','','actor',p,'mandate','','basis','synthetic actual independent buyer');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.equity_fact','tycoon.exchange_equity',v||'{"amount":"9999999999999999"}',t),sc,t));checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.equity_fact','tycoon.exchange_equity',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(NOT tycoon.is_controlled(org,p) AND tycoon.control_at(org,p,before_rev) AND tycoon.fraction_at(org,p,(SELECT revision FROM rpg.installation))=0.4 AND tycoon.balance(person)=before_cash+2 AND rpg.commit(q)=r,'actual disposal and loss of control, no rebate');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.equity_fact','tycoon.exchange_equity',v,t),sc,t));checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.equity_step','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.exchange_equity(jsonb,jsonb)','EXECUTE'),'equity authority private');checks:=checks+1;
 RAISE NOTICE 'candidate equity checks=% passed; minority, majority and disposal receipt verified',checks;
END $$;
