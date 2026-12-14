-- NEW T-21: actual minority and controlled shareholder distributions.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);
 corp uuid;child uuid;ca uuid;cb uuid;person uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');outside uuid;manager uuid;auth_ref uuid:=gen_random_uuid();month_ref date;root_month date;
 v jsonb;q jsonb;r jsonb;before_cash numeric;before_corp numeric;before_child numeric;before_outside numeric;before_debt numeric;checks integer:=0;root_share numeric;root_profit numeric;holder_amount numeric;
 sc text[]:=ARRAY['event.emit','tycoon.distribute'];ind_sc text[]:=ARRAY['event.emit','tycoon.distribute','tycoon.independent_operations'];
BEGIN
 SELECT x.parent,x.child INTO STRICT corp,child FROM tycoon.subsidiary_step x WHERE x.kind='sale' LIMIT 1;
 SELECT id INTO STRICT ca FROM rpg_ledger.accounts WHERE owner_id=corp AND denomination='CR';
 SELECT id INTO STRICT cb FROM rpg_ledger.accounts WHERE owner_id=child AND denomination='CR';
 SELECT a.id INTO STRICT outside FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' AND a.nonnegative ORDER BY tycoon.balance(a.id) DESC LIMIT 1;
 SELECT rr.entity_id INTO STRICT manager FROM rpg.records rr WHERE rr.type='tycoon.independent_management' AND rr.data->>'account'=cb::text LIMIT 1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(auth_ref,'tycoon.independent_management',manager,jsonb_build_object('organization',child,'account',cb,'actions',jsonb_build_array('tycoon.distribute'),'basis','synthetic independent shareholder approval'))),t),ARRAY['record.create'],t));
 SELECT max(l.month_start) INTO month_ref FROM tycoon.month_line l JOIN tycoon.operating_segment s ON s.id=l.segment_id WHERE s.company=cb;
 before_cash:=tycoon.balance(person);before_corp:=tycoon.balance(ca);before_child:=tycoon.balance(cb);before_outside:=tycoon.balance(outside);before_debt:=tycoon.debt('CR');
 v:=jsonb_build_object('company',cb,'month',month_ref::text,'recipient',ca,'other_recipient',outside,'total_minor','500','actor',manager,'mandate',auth_ref,'basis','synthetic actual pro-rata dividend');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v, t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v||jsonb_build_object('recipient',person),t),ind_sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v||jsonb_build_object('actor',p,'mandate',''),t),ind_sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v||'{"total_minor":"1201"}',t),ind_sc,t));checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v,t),ind_sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(cb)=before_child-5 AND tycoon.balance(ca)=before_corp+2 AND tycoon.balance(outside)=before_outside+3 AND tycoon.balance(person)=before_cash AND tycoon.debt('CR')=before_debt AND EXISTS(SELECT 1 FROM tycoon.distribution WHERE company=cb AND holder_minor=200 AND other_minor=300 AND profit_minor=1200) AND rpg.commit(q)=r,'actual immediate corporate shareholder fraction, no personal rebate or duplicate distribution');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v||'{"total_minor":"701"}',t),ind_sc,t));checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v||'{"total_minor":"700"}',t),ind_sc,t);PERFORM pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(cb)=before_child-12 AND tycoon.balance(ca)=before_corp+4.8 AND tycoon.balance(outside)=before_outside+7.2 AND tycoon.balance(person)=before_cash AND (SELECT sum(total_minor) FROM tycoon.distribution WHERE company=cb)=1200,'actual cumulative distribution cannot exceed closed profit');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v||'{"total_minor":"1"}',t),ind_sc,t));checks:=checks+1;
 SELECT l.month_start,sum(l.revenue_minor-l.paid_minor-l.due_minor) INTO STRICT root_month,root_profit FROM tycoon.month_line l JOIN tycoon.operating_segment s ON s.id=l.segment_id WHERE s.company=ca GROUP BY l.month_start HAVING sum(l.revenue_minor-l.paid_minor-l.due_minor)>=100 ORDER BY l.month_start LIMIT 1;
 root_share:=tycoon.fraction_at(corp,p,(SELECT revision FROM rpg.installation));holder_amount:=tycoon.round_minor(100*root_share,1)/100;
 before_corp:=tycoon.balance(ca);before_outside:=tycoon.balance(outside);
 v:=jsonb_build_object('company',ca,'month',root_month::text,'recipient',person,'other_recipient',CASE WHEN root_share<1 THEN outside::text ELSE '' END,'total_minor','100','actor',p,'mandate','','basis','synthetic actual authorized controlled-company dividend');
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.distribution_fact','tycoon.distribute',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(ca)=before_corp-1 AND tycoon.balance(person)=before_cash+holder_amount AND tycoon.balance(outside)=before_outside+1-holder_amount AND tycoon.debt('CR')=before_debt AND rpg.commit(q)=r,'actual personal dividend only immediate ownership entitlement, no rebate');checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.distribution','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.distribute(jsonb,jsonb)','EXECUTE'),'private distribution authority');checks:=checks+1;
 RAISE NOTICE 'candidate distribution checks=% passed; independent and controlled shareholder distributions; zero rebate',checks;
END $$;
