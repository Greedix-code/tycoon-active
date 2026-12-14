-- T-21 NEW: independent invested enterprise accrues and settles actual operating cash, no player mandate/rebate.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);anchor timestamp:=(SELECT o.anchor FROM tycoon.origin o);t bigint:=(SELECT tick FROM rpg.installation);
 corp uuid;child uuid;cb uuid;manager uuid:=gen_random_uuid();management uuid:=gen_random_uuid();customer_owner uuid:=gen_random_uuid();vendor_owner uuid:=gen_random_uuid();customer uuid:=gen_random_uuid();vendor uuid:=gen_random_uuid();source uuid;personal uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');
 seg uuid:=gen_random_uuid();next_seg uuid:=gen_random_uuid();pay uuid:=gen_random_uuid();fact uuid:=gen_random_uuid();v jsonb;effects jsonb;q jsonb;r jsonb;day_n bigint;start_day date;last_day date;month_days integer;before_cash numeric;before_company numeric;checks integer:=0;first_rev bigint;
 reg_sc text[]:=ARRAY['record.create','tycoon.register_segment','tycoon.independent_operations'];pay_sc text[]:=ARRAY['event.emit','record.create','tycoon.payment','tycoon.independent_operations'];close_sc text[]:=ARRAY['event.emit','tycoon.settle_segment'];am_sc text[]:=ARRAY['event.emit','tycoon.amend_segment'];
BEGIN
 SELECT x.parent,x.child INTO STRICT corp,child FROM tycoon.subsidiary_step x WHERE x.kind='sale' LIMIT 1;
 SELECT id INTO STRICT cb FROM rpg_ledger.accounts WHERE owner_id=child AND denomination='CR';
 SELECT a.id INTO STRICT source FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' AND a.nonnegative ORDER BY tycoon.balance(a.id) DESC LIMIT 1;
 PERFORM rpg.require(NOT tycoon.is_controlled(child,p) AND tycoon.fraction_at(child,p,(SELECT revision FROM rpg.installation))>0,'actual independent invested enterprise');
 effects:=jsonb_build_array(pg_temp.entity(manager,'tycoon.actor'),pg_temp.entity(customer_owner,'tycoon.counterparty'),pg_temp.entity(vendor_owner,'tycoon.counterparty'),pg_temp.account(customer,customer_owner,true),pg_temp.account(vendor,vendor_owner,true),pg_temp.transfer(source,customer,'30'));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),ARRAY['entity.create','ledger.account','ledger.transfer'],t));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(management,'tycoon.independent_management',manager,jsonb_build_object('organization',child,'account',cb,'actions',jsonb_build_array('tycoon.register_segment','tycoon.payment','tycoon.refund','tycoon.amend_segment','tycoon.settle_segment','tycoon.period'),'basis','synthetic actual independent management authority'))),t),ARRAY['record.create'],t));
 -- Move only through genuine day/month boundary operations to next month start.
 LOOP
  day_n:=(SELECT coalesce(max(day_index),0)+1 FROM tycoon.day_receipt);t:=tycoon.day_tick(anchor,day_n);start_day:=tycoon.date_at(anchor,day_n);
  IF extract(day FROM start_day)=1 THEN
   PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],t)||jsonb_build_object('stop_at_due',true));
   PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.period','{}',t)),ARRAY['tycoon.period'],t));
  END IF;
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
  EXIT WHEN extract(day FROM start_day)=1;
 END LOOP;
 last_day:=(start_day+interval '1 month')::date;month_days:=last_day-start_day;before_cash:=tycoon.balance(personal);before_company:=tycoon.balance(cb);
 v:=jsonb_build_object('company',cb,'customer',customer,'vendor',vendor,'start_date',start_day::text,'end_date',(start_day+2)::text,'actor',manager,'mandate',management,'basis','synthetic actual independent two-day operating agreement','quote',jsonb_build_object('base',(month_days*1000)::text,'days','2','month_days',month_days::text,'productivity','1','demand','1','expense_ratio','0.4','fixed_expense','0'));
 effects:=pg_temp.retime(jsonb_build_array(pg_temp.record(seg,'tycoon.operating_segment',child,v),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',seg))),t);
 PERFORM pg_temp.reject(pg_temp.time_req(effects,ARRAY['record.create','tycoon.register_segment'],t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(seg,'tycoon.operating_segment',child,v||jsonb_build_object('actor',p,'mandate','')),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',seg))),t),reg_sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(effects,reg_sc,t));
 PERFORM rpg.require(tycoon.reserved_balance(cb)=8 AND NOT(SELECT rebate_eligible FROM tycoon.operating_segment WHERE id=seg) AND tycoon.balance(cb)=before_company,'independent funded reserve with no personal authority or money');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.transfer(cb,vendor,'1')),t),ARRAY['ledger.transfer'],t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.control_change_fact','tycoon.change_control',jsonb_build_object('principal',p,'organization',corp,'ownership_fraction','0','control_basis','no_control','basis','synthetic attempted parent change while subsidiary obligations open'),t),ARRAY['event.emit','tycoon.change_control'],t));checks:=checks+1;
 effects:=pg_temp.retime(jsonb_build_array(pg_temp.fact(fact,'payment',cb,vendor,'1','external'),pg_temp.record(pay,'tycoon.payment_intent',child,jsonb_build_object('actor',manager,'mandate',management,'debit',cb,'credit',vendor,'amount','1','classification','external','actual_basis',fact,'segment_id',seg)),pg_temp.e('tycoon.payment',jsonb_build_object('intent_id',pay))),t);
 PERFORM pg_temp.reject(pg_temp.time_req(effects,ARRAY['event.emit','record.create','tycoon.payment'],t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(effects,pay_sc,t));
 PERFORM rpg.require(tycoon.paid_minor(seg)=100 AND tycoon.reserved_balance(cb)=7 AND tycoon.balance(cb)=before_company-1 AND tycoon.balance(personal)=before_cash AND EXISTS(SELECT 1 FROM tycoon.finance WHERE id=pay AND NOT eligible AND gross_rebate=0),'actual immediate independent expense no rebate');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.refund_effects(gen_random_uuid(),gen_random_uuid(),child,manager,management::text,pay,vendor,cb,'0.50'),t),ARRAY['event.emit','record.create','tycoon.refund','tycoon.independent_operations'],t));
 PERFORM rpg.require(tycoon.paid_minor(seg)=50 AND tycoon.reserved_balance(cb)=7.5 AND tycoon.balance(cb)=before_company-0.5 AND tycoon.balance(personal)=before_cash,'independent refund preserves zero original rebate and reserve');checks:=checks+1;
 day_n:=day_n+1;t:=tycoon.day_tick(anchor,day_n);PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.segment_amendment_fact','tycoon.amend_segment',jsonb_build_object('segment_id',seg,'end_date',(start_day+1)::text,'actor',manager,'mandate',management,'basis','synthetic independent prospective split'),t),am_sc,t));
 q:=pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.segment_close_fact','tycoon.settle_segment',jsonb_build_object('segment_id',seg,'actor',manager,'mandate',management,'basis','synthetic actual independent accrued settlement'),t),close_sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(cb)=before_company+6 AND tycoon.balance(personal)=before_cash AND tycoon.reserved_balance(cb)=0 AND EXISTS(SELECT 1 FROM tycoon.segment_close WHERE segment_id=seg AND revenue_minor=1000 AND paid_minor=50 AND due_minor=350 AND gross_rebate_minor=0 AND rebate_id IS NULL) AND rpg.commit(q)=r,'actual independent early close, exact net earnings and zero rebate');checks:=checks+1;
 v:=v||jsonb_build_object('start_date',(start_day+1)::text,'quote',(v->'quote')||'{"days":"1"}');
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(next_seg,'tycoon.operating_segment',child,v),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',next_seg))),t),reg_sc,t));
 PERFORM rpg.require(tycoon.reserved_balance(cb)=4,'remaining independent funded reserve');checks:=checks+1;
 LOOP
  day_n:=day_n+1;t:=tycoon.day_tick(anchor,day_n);
  EXIT WHEN tycoon.date_at(anchor,day_n)=last_day;
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
 END LOOP;
 PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],t)||jsonb_build_object('stop_at_due',true));
 q:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.period','{}',t)),ARRAY['tycoon.period'],t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(cb)=before_company+12 AND tycoon.balance(personal)=before_cash AND tycoon.balance(customer)=10 AND tycoon.balance(vendor)=8 AND tycoon.reserved_balance(cb)=0 AND (SELECT count(*) FROM tycoon.month_line WHERE month_start=start_day)=2 AND (SELECT sum(gross_rebate_minor) FROM tycoon.month_line WHERE month_start=start_day)=0 AND (SELECT gross FROM tycoon.month_rebate WHERE month_start=start_day AND currency='CR')=0 AND tycoon.operating_count(p,(SELECT revision FROM rpg.installation))=0 AND rpg.commit(q)=r,'actual independent month settlement, no duplicate early line or rebate or operating control award');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['tycoon.daily'],t));
 RAISE NOTICE 'candidate independent operation checks=% passed; two independent accrued lines, zero rebate and exact monthly cash',checks;
END $$;
