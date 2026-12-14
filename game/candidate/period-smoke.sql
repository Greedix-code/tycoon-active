-- Synthetic fixture only. Continues candidate finance and System smoke.
CREATE FUNCTION pg_temp.retime(effects jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT coalesce(jsonb_agg(jsonb_set(v,'{tick}',to_jsonb(t::text)) ORDER BY ord),'[]'::jsonb) FROM jsonb_array_elements(effects) WITH ORDINALITY x(v,ord)
$$;
CREATE FUNCTION pg_temp.segment_event(fid uuid,typ text,action text,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',fid,'type',typ,'visibility','private','data',v),t),pg_temp.at_effect(action,jsonb_build_object('fact_id',fid),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority); company_owner uuid:=(SELECT owner_id FROM tycoon.control LIMIT 1);
 business uuid; personal uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR'); seller uuid; customer_owner uuid:=gen_random_uuid(); customer uuid:=gen_random_uuid(); seg uuid:=gen_random_uuid(); overlapping uuid:=gen_random_uuid(); expense uuid:=gen_random_uuid(); fact uuid:=gen_random_uuid(); t bigint:=(SELECT tick FROM rpg.installation); anchor timestamp:=(SELECT origin.anchor FROM tycoon.origin); boundary bigint:=tycoon.day_tick(anchor,22); data jsonb; effects jsonb; q jsonb; result jsonb; day_n integer; checks integer:=0;
 pay_scopes text[]:=ARRAY['event.emit','record.create','tycoon.payment']; refund_scopes text[]:=ARRAY['event.emit','record.create','tycoon.refund'];
BEGIN
 SELECT id INTO STRICT business FROM rpg_ledger.accounts WHERE owner_id=company_owner AND denomination='CR';
 SELECT a.id INTO STRICT seller FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR';
 PERFORM rpg.require(tycoon.balance(business)=70 AND tycoon.balance(personal)=30,'fixture opening balances');
 -- External customer is independently funded via a non-controlled transfer; no issuer bypass.
 effects:=jsonb_build_array(pg_temp.entity(customer_owner,'tycoon.counterparty'),pg_temp.account(customer,customer_owner,true),pg_temp.transfer(seller,customer,'200'));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),ARRAY['entity.create','ledger.account','ledger.transfer'],t));
 data:=jsonb_build_object('company',business,'customer',customer,'vendor',seller,'start_date','2000-01-18','end_date','2000-02-01','actor',p,'mandate','','basis','synthetic independent operating terms','quote',jsonb_build_object('base','31000','days','14','month_days','31','productivity','1','demand','1','expense_ratio','0.4','fixed_expense','0'));
 effects:=jsonb_build_array(pg_temp.record(seg,'tycoon.operating_segment',company_owner,data),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',seg)));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),ARRAY['record.create','tycoon.register_segment'],t));
 PERFORM rpg.require(tycoon.reserved_balance(business)=56 AND tycoon.available(business)=14,'reservation arithmetic');checks:=checks+1;
 -- Changing actual control while an affected segment remains open must stop, not erase reserved obligations.
 DECLARE control_fact uuid:=gen_random_uuid();
 BEGIN
  PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',control_fact,'type','tycoon.control_change_fact','visibility','private','data',jsonb_build_object('principal',p,'organization',company_owner,'ownership_fraction','0','control_basis','no_control','basis','synthetic attempted transfer with existing obligations')),t),pg_temp.at_effect('tycoon.change_control',jsonb_build_object('fact_id',control_fact),t)),ARRAY['event.emit','tycoon.change_control'],t));
  PERFORM rpg.require(tycoon.is_controlled(company_owner,p) AND tycoon.reserved_balance(business)=56,'unclosed operating obligation preserved');
 END;checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),company_owner,p,'',business,seller,'15','external'),t),pay_scopes,t);
 PERFORM pg_temp.reject(q);checks:=checks+1;
 q:=pg_temp.time_req(pg_temp.retime(jsonb_build_array(pg_temp.record(overlapping,'tycoon.operating_segment',company_owner,data),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',overlapping))),t),ARRAY['record.create','tycoon.register_segment'],t);
 PERFORM pg_temp.reject(q);checks:=checks+1;
 -- Actual day boundary before the segment begins.
 t:=tycoon.day_tick(anchor,8);
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
 effects:=jsonb_build_array(pg_temp.fact(fact,'payment',business,seller,'10','external'),pg_temp.record(expense,'tycoon.payment_intent',company_owner,jsonb_build_object('actor',p,'mandate','','debit',business,'credit',seller,'amount','10','classification','external','actual_basis',fact,'segment_id',seg)),pg_temp.e('tycoon.payment',jsonb_build_object('intent_id',expense)));
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),pay_scopes,t));
 PERFORM rpg.require(tycoon.paid_minor(seg)=1000 AND tycoon.reserved_balance(business)=46 AND tycoon.balance(business)=60 AND tycoon.available(business)=14 AND tycoon.balance(personal)=50,'immediate expense reserve release');checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.refund_effects(gen_random_uuid(),gen_random_uuid(),company_owner,p,'',expense,seller,business,'5'),t),refund_scopes,t));
 PERFORM rpg.require(tycoon.paid_minor(seg)=500 AND tycoon.reserved_balance(business)=51 AND tycoon.balance(business)=65 AND tycoon.available(business)=14 AND tycoon.balance(personal)=40,'linked refund restores reserve');checks:=checks+1;
 -- Prospective split after one actual operating day; preserve the paid amount and replace only future days.
 t:=tycoon.day_tick(anchor,9);
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
 DECLARE amendment uuid:=gen_random_uuid();replacement uuid:=gen_random_uuid();fact_data jsonb;req jsonb;receipt jsonb;old_rev bigint;settle_id uuid:=gen_random_uuid();close_data jsonb;control_data jsonb;third uuid:=gen_random_uuid();second_amend uuid:=gen_random_uuid();
 BEGIN
  old_rev:=(SELECT revision FROM rpg.installation);
  fact_data:=jsonb_build_object('segment_id',seg,'end_date','2000-01-19','actor',p,'mandate','','basis','synthetic prospective operating change');
  req:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',amendment,'type','tycoon.segment_amendment_fact','visibility','private','data',fact_data||'{"end_date":"2000-01-18"}'),t),pg_temp.at_effect('tycoon.amend_segment',jsonb_build_object('fact_id',amendment),t)),ARRAY['event.emit','tycoon.amend_segment'],t);
  PERFORM pg_temp.reject(req);checks:=checks+1;
  req:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',amendment,'type','tycoon.segment_amendment_fact','visibility','private','data',fact_data),t),pg_temp.at_effect('tycoon.amend_segment',jsonb_build_object('fact_id',amendment),t)),ARRAY['event.emit','tycoon.amend_segment'],t);
  receipt:=pg_temp.checked(req);
  PERFORM rpg.require((tycoon.segment_at(seg,old_rev)).end_date='2000-02-01'::date AND (tycoon.segment_at(seg,old_rev+1)).end_date='2000-01-19'::date AND tycoon.paid_minor(seg)=500 AND tycoon.reserved_balance(business)=0 AND rpg.commit(req)=receipt,'immutable split, paid cost preserved, uncommitted future reserve released');checks:=checks+1;
  close_data:=jsonb_build_object('segment_id',seg,'actor',p,'mandate','','basis','synthetic actual accrued settlement before prospective control change');
  req:=pg_temp.time_req(pg_temp.segment_event(settle_id,'tycoon.segment_close_fact','tycoon.settle_segment',close_data,t),ARRAY['event.emit','tycoon.settle_segment'],t);
  receipt:=pg_temp.checked(req);
  PERFORM rpg.require(tycoon.balance(business)=75 AND tycoon.balance(personal)=40 AND tycoon.reserved_balance(business)=0 AND EXISTS(SELECT 1 FROM tycoon.segment_close WHERE segment_id=seg AND paid_minor=500 AND due_minor=0 AND revenue_minor=1000) AND rpg.commit(req)=receipt,'actual accrued revenue, paid cost retained, no duplicate rebate');checks:=checks+1;
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.segment_event(gen_random_uuid(),'tycoon.segment_close_fact','tycoon.settle_segment',close_data,t),ARRAY['event.emit','tycoon.settle_segment'],t));checks:=checks+1;
  old_rev:=(SELECT revision FROM rpg.installation);
  control_data:=jsonb_build_object('principal',p,'organization',company_owner,'ownership_fraction','0','control_basis','no_control','basis','synthetic actual disposal of governance after accrued close');
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.segment_event(gen_random_uuid(),'tycoon.control_change_fact','tycoon.change_control',control_data,t),ARRAY['event.emit','tycoon.change_control'],t));
  PERFORM rpg.require(NOT tycoon.is_controlled(company_owner,p) AND tycoon.control_at(company_owner,p,old_rev) AND tycoon.balance(business)=75,'actual control change before month end with frozen accrued line');checks:=checks+1;
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.segment_event(gen_random_uuid(),'tycoon.control_change_fact','tycoon.change_control',control_data||'{"ownership_fraction":"1","control_basis":"majority"}',t),ARRAY['event.emit','tycoon.change_control'],t));
  data:=data||jsonb_build_object('start_date','2000-01-19','quote',(data->'quote')||'{"days":"13","expense_ratio":"0.4"}');
  effects:=jsonb_build_array(pg_temp.record(replacement,'tycoon.operating_segment',company_owner,data),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',replacement)));
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),ARRAY['record.create','tycoon.register_segment'],t));
  PERFORM rpg.require(tycoon.reserved_balance(business)=52 AND tycoon.available(business)=23,'new prospective segment funded separately');checks:=checks+1;
  close_data:=close_data||jsonb_build_object('segment_id',replacement);
  PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.segment_event(gen_random_uuid(),'tycoon.segment_close_fact','tycoon.settle_segment',close_data,t),ARRAY['event.emit','tycoon.settle_segment'],t));checks:=checks+1;
  t:=tycoon.day_tick(anchor,10);
  PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',t)),ARRAY['time.advance','tycoon.daily'],t));
  fact_data:=jsonb_build_object('segment_id',replacement,'end_date','2000-01-20','actor',p,'mandate','','basis','synthetic prospective second split');
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.segment_event(second_amend,'tycoon.segment_amendment_fact','tycoon.amend_segment',fact_data,t),ARRAY['event.emit','tycoon.amend_segment'],t));
  req:=pg_temp.time_req(pg_temp.segment_event(gen_random_uuid(),'tycoon.segment_close_fact','tycoon.settle_segment',close_data,t),ARRAY['event.emit','tycoon.settle_segment'],t);
  receipt:=pg_temp.checked(req);
  PERFORM rpg.require(tycoon.balance(business)=81 AND tycoon.balance(personal)=48 AND tycoon.reserved_balance(business)=0 AND EXISTS(SELECT 1 FROM tycoon.segment_close WHERE segment_id=replacement AND due_minor=400 AND gross=8 AND net=8) AND rpg.commit(req)=receipt,'actual early expense and exact rebate, reserve released');checks:=checks+1;
  data:=data||jsonb_build_object('start_date','2000-01-20','quote',(data->'quote')||'{"days":"12"}');
  effects:=jsonb_build_array(pg_temp.record(third,'tycoon.operating_segment',company_owner,data),pg_temp.e('tycoon.register_segment',jsonb_build_object('segment_id',third)));
  PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(effects,t),ARRAY['record.create','tycoon.register_segment'],t));
  PERFORM rpg.require(tycoon.reserved_balance(business)=48 AND tycoon.available(business)=33,'new period obligations only');checks:=checks+1;
 END;
 -- Cannot close prematurely.
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.period','{}',t)),ARRAY['tycoon.period'],t));checks:=checks+1;
 -- Resolve every ordinary day through the last day of the month, stop exactly at month end.
 effects:='[]';
 FOR day_n IN 11..21 LOOP effects:=effects||jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',tycoon.day_tick(anchor,day_n))); END LOOP;
 q:=pg_temp.time_req(effects,ARRAY['time.advance','tycoon.daily'],boundary)||jsonb_build_object('stop_at_due',true);
 PERFORM pg_temp.checked(q);
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=boundary AND (SELECT count(*) FROM tycoon.day_receipt)=21 AND NOT EXISTS(SELECT 1 FROM tycoon.month_close),'exact unresolved month boundary');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req('[]',ARRAY['time.advance'],boundary+1));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',boundary)),ARRAY['tycoon.daily'],boundary));checks:=checks+1;
 q:=pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.period','{}',boundary)),ARRAY['tycoon.period'],boundary);
 result:=pg_temp.checked(q);
 PERFORM rpg.require((SELECT count(*) FROM tycoon.month_close)=1 AND (SELECT count(*) FROM tycoon.month_line)=3 AND (SELECT gross FROM tycoon.month_rebate WHERE currency='CR')=96 AND (SELECT sum(gross) FROM tycoon.segment_close)=8 AND (SELECT paid_minor FROM tycoon.month_line WHERE segment_id=seg)=500 AND (SELECT due_minor FROM tycoon.month_line WHERE segment_id=seg)=0 AND (SELECT sum(due_minor) FROM tycoon.month_line)=5200 AND tycoon.balance(business)=153 AND tycoon.balance(personal)=144 AND tycoon.reserved_balance(business)=0 AND rpg.commit(q)=result,'atomic month close and exact prior deduction');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.period','{}',boundary)),ARRAY['tycoon.period'],boundary));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req('[]',ARRAY['time.advance'],boundary+1));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.daily','{}',boundary)),ARRAY['tycoon.daily'],boundary));
 PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],boundary+1));
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.segment_close','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.settle_segment(jsonb,jsonb)','EXECUTE'),'private accrued settlement authority');checks:=checks+1;
 PERFORM rpg.require((SELECT tick FROM rpg.installation)=boundary+1 AND (SELECT count(*) FROM tycoon.day_receipt)=22 AND (SELECT count(*) FROM tycoon.entitlement WHERE source_kind='daily')=22,'month rollover and daily credit once');checks:=checks+1;
 RAISE NOTICE 'candidate period checks=% passed; no private details emitted',checks;
END $$;
