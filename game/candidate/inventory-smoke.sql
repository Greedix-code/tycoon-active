-- Synthetic physical asset, actual title payment, no forced reward or fictional campaign state.
DO $$
DECLARE p uuid:=(SELECT principal FROM tycoon.authority);t bigint:=(SELECT tick FROM rpg.installation);f rpg.installation%ROWTYPE;
 a uuid:=gen_random_uuid();title_ref uuid:=gen_random_uuid();buy_ref uuid:=gen_random_uuid();pay_ref uuid:=gen_random_uuid();
 profile uuid:=gen_random_uuid();profile2 uuid:=gen_random_uuid();site uuid:=gen_random_uuid();k uuid:=gen_random_uuid();store_ref uuid:=gen_random_uuid();withdraw_ref uuid:=gen_random_uuid();store2 uuid:=gen_random_uuid();project_ref uuid:=gen_random_uuid();
 person uuid:=(SELECT beneficiary FROM tycoon.treasury WHERE currency='CR');dealer uuid;dcr uuid;v jsonb;item jsonb;terms jsonb;effects jsonb;q jsonb;r jsonb;report jsonb;before_rev bigint;balance0 numeric;checks integer:=0;
 sc text[]:=ARRAY['record.create','event.emit','tycoon.inventory_move'];
BEGIN
 SELECT a1.id,a1.owner_id INTO STRICT dcr,dealer FROM rpg_ledger.accounts a1 JOIN rpg_ledger.transfers tr ON tr.credit=a1.id JOIN tycoon.fx_settlement x ON x.sell_transfer=tr.id LIMIT 1;
 PERFORM pg_temp.checked(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('entity.create',jsonb_build_object('id',a,'type','tycoon.asset','label','synthetic actual portable tool','visibility','private'),t),
 pg_temp.at_effect('entity.create',jsonb_build_object('id',site,'type','tycoon.place','label','synthetic known safe site','visibility','private'),t),
 pg_temp.at_effect('record.create',jsonb_build_object('id',k,'type','tycoon.knowledge','entity_id',p,'schema_version',1,'visibility','private','data',jsonb_build_object('subject_id',site,'claim','synthetic known accessible placement','source','synthetic actual perception','confidence','verified','disclosed_tick',t::text)),t)),ARRAY['entity.create','record.create'],t));
 terms:=jsonb_build_object('asset_id',a,'ownership_fraction','1','control',true,'description','synthetic portable tool','denomination','CR');
 v:=jsonb_build_object('kind','purchase','asset_id',a,'prior_step','','from_owner',dealer,'to_owner',p,'title_id',title_ref,'debit',person,'credit',dcr,'amount','1','payment_id',pay_ref,'actor',p,'mandate','','basis','synthetic actual portable tool purchase');
 item:=jsonb_build_object('name','synthetic research tool','category','instrument','condition','intact charged and unchanged','basis','synthetic physical inspection','nonliving',true,'portable',true,'compatible',true,'tool',true);
 effects:=jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',title_ref,'type','tycoon.asset_title','entity_id',p,'schema_version',1,'visibility','private','data',terms),t))||pg_temp.retime(pg_temp.payment_effects(pay_ref,gen_random_uuid(),p,p,'',person,dcr,'1','external'),t)||pg_temp.economic_fact(buy_ref,'tycoon.title_exchange_fact','tycoon.exchange_title',v,t);
 PERFORM pg_temp.checked(pg_temp.time_req(effects,ARRAY['record.create','event.emit','tycoon.payment','tycoon.exchange_title'],t));
 v:=jsonb_build_object('principal',p,'asset_id',a,'prior_id','','kind','store','profile_id',profile,'destination','','knowledge_id','','consent',true,'safe',true,'accessible',true,'within_reach',true,'within_perception',true,'basis','synthetic actual voluntary storage');
 effects:=jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',profile,'type','tycoon.portable_item','entity_id',a,'schema_version',1,'visibility','private','data',item),t));
 PERFORM pg_temp.reject(pg_temp.time_req(effects,ARRAY['record.create'],t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_set(effects,'{0,args,data,nonliving}','false')||pg_temp.economic_fact(store_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(effects||pg_temp.economic_fact(store_ref,'tycoon.inventory_fact','tycoon.inventory_move',v||'{"consent":false}',t),sc,t));checks:=checks+1;
 before_rev:=(SELECT revision FROM rpg.installation);balance0:=tycoon.balance(person);
 q:=pg_temp.time_req(effects||pg_temp.economic_fact(store_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(tycoon.inventory_stored(a,before_rev+1) AND NOT tycoon.inventory_stored(a,before_rev) AND tycoon.balance(person)=balance0 AND rpg.commit(q)=r,'actual storage exact retry, ownership and cash unchanged');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.inventory_fact','tycoon.inventory_move',v||jsonb_build_object('prior_id',store_ref),t),sc,t));checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.patch',jsonb_build_object('id',profile,'expected_revision',(SELECT revision::text FROM rpg.records WHERE id=profile),'set','{"condition":"synthetic deterioration"}'::jsonb),t)),ARRAY['record.patch'],t));checks:=checks+1;
 DECLARE sale_title uuid:=gen_random_uuid();sale_fact uuid:=gen_random_uuid();sale jsonb;
 BEGIN
  sale:=jsonb_build_object('kind','sale','asset_id',a,'prior_step',buy_ref,'from_owner',p,'to_owner',dealer,'title_id',sale_title,'debit',dcr,'credit',person,'amount','1','payment_id','','actor',p,'mandate','','basis','synthetic attempted sale while stored');
  PERFORM pg_temp.reject(pg_temp.time_req(jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',sale_title,'type','tycoon.asset_title','entity_id',dealer,'schema_version',1,'visibility','private','data',terms),t))||pg_temp.economic_fact(sale_fact,'tycoon.title_exchange_fact','tycoon.exchange_title',sale,t),ARRAY['record.create','event.emit','tycoon.exchange_title'],t));checks:=checks+1;
 END;
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_inventory(f.id,f.revision,f.context_epoch,f.config_digest,NULL,1);
 PERFORM rpg.require(jsonb_array_length(report->'items')=1 AND report#>>'{items,0,asset_id}'=a::text AND report#>>'{items,0,condition}'=item->>'condition' AND position('basis' in report::text)=0,'safe targeted stored inventory read');checks:=checks+1;
 -- One minute elapsed without any mutation to suspended stored condition.
 PERFORM pg_temp.checked(pg_temp.time_req('[]',ARRAY['time.advance'],t+1));t:=t+1;
 PERFORM rpg.require((tycoon.inventory_at(a,(SELECT revision FROM rpg.installation))).frozen_condition#>'{data}'=item AND tycoon.inventory_stored(a,(SELECT revision FROM rpg.installation)),'condition frozen across authorized elapsed time');checks:=checks+1;
 v:=v||jsonb_build_object('kind','withdraw','prior_id',store_ref,'destination',site,'knowledge_id',k,'within_reach',false);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(withdraw_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t));checks:=checks+1;
 v:=v||'{"within_reach":true}';q:=pg_temp.time_req(pg_temp.economic_fact(withdraw_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(NOT tycoon.inventory_stored(a,(SELECT revision FROM rpg.installation)) AND (tycoon.inventory_at(a,(SELECT revision FROM rpg.installation))).destination=site AND (tycoon.inventory_at(a,(SELECT revision FROM rpg.installation))).frozen_condition#>'{data}'=item AND rpg.commit(q)=r,'safe direct placement restores exact condition');checks:=checks+1;
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(gen_random_uuid(),'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t));checks:=checks+1;
 v:=v||jsonb_build_object('kind','store','prior_id',withdraw_ref,'profile_id',profile2,'destination','','knowledge_id','');
 effects:=jsonb_build_array(pg_temp.at_effect('record.create',jsonb_build_object('id',profile2,'type','tycoon.portable_item','entity_id',a,'schema_version',1,'visibility','private','data',item),t));
 PERFORM pg_temp.checked(pg_temp.time_req(effects||pg_temp.economic_fact(store2,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t));
 v:=v||jsonb_build_object('kind','project','prior_id',store2,'destination',site,'knowledge_id',k,'within_reach',false,'within_perception',false);
 PERFORM pg_temp.reject(pg_temp.time_req(pg_temp.economic_fact(project_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t));checks:=checks+1;
 v:=v||'{"within_perception":true}';q:=pg_temp.time_req(pg_temp.economic_fact(project_ref,'tycoon.inventory_fact','tycoon.inventory_move',v,t),sc,t);r:=pg_temp.checked(q);
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.inventory_step WHERE id=project_ref AND kind='project' AND stage>=5 AND destination=site) AND NOT tycoon.inventory_stored(a,(SELECT revision FROM rpg.installation)) AND rpg.commit(q)=r,'earned tool projection, no duplicate custody');checks:=checks+1;
 SELECT * INTO STRICT f FROM rpg.installation;report:=tycoon.read_inventory(f.id,f.revision,f.context_epoch,f.config_digest);
 PERFORM rpg.require(report->'items'='[]' AND (SELECT count(*) FROM tycoon.inventory_step WHERE asset_id=a)=4 AND NOT has_table_privilege('candidate_untrusted','tycoon.inventory_step','SELECT') AND NOT has_function_privilege('candidate_untrusted','tycoon.inventory_move(jsonb,jsonb)','EXECUTE'),'inventory receipt and authority private');checks:=checks+1;
 RAISE NOTICE 'candidate inventory checks=% passed; actual title, suspended condition, direct placement and earned projection',checks;
END $$;
