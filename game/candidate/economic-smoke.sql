-- Continues disposable synthetic fixture; no actual campaign data.
CREATE FUNCTION pg_temp.economic_fact(id uuid,typ text,action text,v jsonb,t bigint) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(pg_temp.at_effect('event.emit',jsonb_build_object('id',id,'type',typ,'visibility','private','data',v),t),pg_temp.at_effect(action,jsonb_build_object('fact_id',id),t))
$$;
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);corp uuid:=(SELECT owner_id FROM tycoon.control LIMIT 1);personal uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');business uuid;issuer_owner uuid;mint_vm uuid:=gen_random_uuid();vm uuid:=gen_random_uuid();dealer uuid:=gen_random_uuid();dcr uuid:=gen_random_uuid();dvm uuid:=gen_random_uuid();external_owner uuid:=gen_random_uuid();source_vm uuid:=gen_random_uuid();source_cr uuid;vendor uuid;
 fid uuid;v jsonb;q jsonb;r jsonb;rev bigint;initial_cr numeric;initial_vm numeric;count_fin bigint;before_bal numeric;checks integer:=0;
 fx_sc text[]:=ARRAY['event.emit','tycoon.fx'];control_sc text[]:=ARRAY['event.emit','tycoon.change_control'];
BEGIN
 SELECT id INTO STRICT business FROM rpg_ledger.accounts WHERE owner_id=corp AND denomination='CR';
 SELECT a.owner_id INTO STRICT issuer_owner FROM rpg_ledger.accounts a JOIN tycoon.treasury tr ON tr.issuer=a.id WHERE tr.currency='CR';
 SELECT a.id INTO STRICT source_cr FROM rpg_ledger.accounts a JOIN rpg.entities e ON e.id=a.owner_id WHERE e.type='tycoon.counterparty' AND a.denomination='CR' ORDER BY tycoon.balance(a.id) DESC LIMIT 1;
 -- Establish independent dealer with existing external funding, and independent VM issuer before recognition.
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(
 pg_temp.at_effect('entity.create',jsonb_build_object('id',dealer,'type','tycoon.counterparty','label','synthetic independent exchange dealer','visibility','private'),t),
 pg_temp.at_effect('entity.create',jsonb_build_object('id',external_owner,'type','tycoon.organization','label','synthetic independent currency source','visibility','private'),t),
 pg_temp.at_effect('ledger.account',jsonb_build_object('id',vm,'owner_id',p,'denomination','VM','label','synthetic VM personal','nonnegative',true),t),
 pg_temp.at_effect('ledger.account',jsonb_build_object('id',mint_vm,'owner_id',issuer_owner,'denomination','VM','label','synthetic VM System issuer','nonnegative',false),t),
 pg_temp.at_effect('ledger.account',jsonb_build_object('id',source_vm,'owner_id',external_owner,'denomination','VM','label','synthetic VM independent source','nonnegative',false),t),
 pg_temp.at_effect('ledger.account',jsonb_build_object('id',dvm,'owner_id',dealer,'denomination','VM','label','synthetic VM dealer','nonnegative',true),t),
 pg_temp.at_effect('ledger.account',jsonb_build_object('id',dcr,'owner_id',dealer,'denomination','CR','label','synthetic CR dealer','nonnegative',true),t),
 pg_temp.at_effect('ledger.transfer',jsonb_build_object('id',gen_random_uuid(),'debit',source_vm,'credit',dvm,'amount','1000'),t)
 ),ARRAY['entity.create','ledger.account','ledger.transfer'],t));
 v:=jsonb_build_object('sell_account',personal,'buy_account',vm,'dealer_sell',dcr,'dealer_buy',dvm,'sell_amount','10.01','rate_numerator','2','rate_denominator','3','quote_key','synthetic independent settled quote','basis','actual synthetic independently offered exchange','actor',p,'mandate','');
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.fx_fact','tycoon.fx',v,t),fx_sc,t));checks:=checks+1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.recognize_currency',jsonb_build_object('beneficiary',vm,'issuer',mint_vm),t)),ARRAY['tycoon.recognize_currency'],t));
 PERFORM rpg.require(tycoon.balance(vm)=0 AND EXISTS(SELECT 1 FROM tycoon.treasury WHERE currency='VM'),'recognition creates no invented funds');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('tycoon.recognize_currency',jsonb_build_object('beneficiary',vm,'issuer',mint_vm),t)),ARRAY['tycoon.recognize_currency'],t));checks:=checks+1;
 initial_cr:=tycoon.balance(personal);initial_vm:=tycoon.balance(vm);count_fin:=(SELECT count(*) FROM tycoon.finance);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.fx_fact','tycoon.fx',v||'{"sell_amount":"999999999999"}',t),fx_sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.fx_fact','tycoon.fx',v||'{"rate_denominator":"0"}',t),fx_sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.fx_fact','tycoon.fx',v||jsonb_build_object('dealer_buy',vm),t),fx_sc,t));checks:=checks+1;
 fid:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.economic_fact(fid,'tycoon.fx_fact','tycoon.fx',v,t),fx_sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.balance(personal)=initial_cr-10.01 AND tycoon.balance(vm)=initial_vm+6.67 AND tycoon.balance(dcr)=10.01 AND tycoon.balance(dvm)=993.33 AND (SELECT count(*) FROM tycoon.finance)=count_fin AND rpg.commit(q)=r AND EXISTS(SELECT 1 FROM tycoon.fx_settlement WHERE id=fid AND buy_amount=6.67),'atomic two-leg exact round, no rebate and replay');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(fid,'tycoon.fx_fact','tycoon.fx',v,t),fx_sc,t));checks:=checks+1;
 -- Actual separately charged exchange service is an external expense in its settled denomination.
 before_bal:=tycoon.balance(vm);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',vm,dvm,'0.50','external'),t),ARRAY['event.emit','record.create','tycoon.payment'],t));
 PERFORM rpg.require(tycoon.balance(vm)=before_bal+0.50 AND (SELECT eligible AND gross_rebate=1 AND currency='VM' FROM tycoon.finance ORDER BY seq DESC LIMIT 1),'genuine exchange fee rebates only fee, in actual currency');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('ledger.transfer',jsonb_build_object('id',gen_random_uuid(),'debit',personal,'credit',dcr,'amount','1'),t)),ARRAY['ledger.transfer'],t));checks:=checks+1;
 -- Prospective loss/reacquisition changes current payment eligibility but not prior receipts.
 rev:=(SELECT revision FROM rpg.installation);
 v:=jsonb_build_object('principal',p,'organization',corp,'ownership_fraction','0.25','control_basis','no_control','basis','actual synthetic governance transition');
 fid:=gen_random_uuid();q:=pg_temp.time_req(pg_temp.economic_fact(fid,'tycoon.control_change_fact','tycoon.change_control',v,t),control_sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(NOT tycoon.is_controlled(corp,p) AND tycoon.control_at(corp,p,rev) AND rpg.commit(q)=r,'prospective control history and exact replay');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),corp,p,'',business,dcr,'1','external'),t),ARRAY['event.emit','record.create','tycoon.payment'],t));checks:=checks+1;
 before_bal:=tycoon.balance(personal);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,business,'1','external'),t),ARRAY['event.emit','record.create','tycoon.payment'],t));
 PERFORM rpg.require(tycoon.balance(personal)=before_bal+1 AND (SELECT eligible FROM tycoon.finance ORDER BY seq DESC LIMIT 1),'payment to actual formerly controlled independent business eligible');checks:=checks+1;
 v:=v||'{"ownership_fraction":"0.75","control_basis":"majority"}';
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.control_change_fact','tycoon.change_control',v,t),control_sc,t));
 PERFORM rpg.require(tycoon.is_controlled(corp,p) AND NOT tycoon.control_at(corp,p,rev+1),'reacquisition preserves historical loss');checks:=checks+1;
 before_bal:=tycoon.balance(personal);
 PERFORM pg_temp.checked(pg_temp.time_req(pg_temp.retime(pg_temp.payment_effects(gen_random_uuid(),gen_random_uuid(),p,p,'',personal,business,'1','external'),t),ARRAY['event.emit','record.create','tycoon.payment'],t));
 PERFORM rpg.require(tycoon.balance(personal)=before_bal-1 AND NOT(SELECT eligible FROM tycoon.finance ORDER BY seq DESC LIMIT 1),'reacquired internal payment not eligible');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.opening_cash_fact','tycoon.opening_cash',jsonb_build_object('principal',p,'basis','synthetic late grant'),t),ARRAY['event.emit','tycoon.opening_cash','tycoon.genesis'],t));checks:=checks+1;
 PERFORM rpg.require(NOT has_table_privilege('candidate_untrusted','tycoon.fx_settlement','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.change_control(jsonb,jsonb)','EXECUTE'),'private economic authority');checks:=checks+1;
 RAISE NOTICE 'candidate economic checks=% passed; control history and exact exchange verified',checks;
END $$;
