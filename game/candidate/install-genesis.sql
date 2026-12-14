-- Phase 9I: complete candidate-only awakening in one explicitly authorized first operation.
-- No installation is created here. Actual identities are supplied by the authorized GM.
CREATE TABLE tycoon.genesis_receipt(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),id uuid NOT NULL UNIQUE REFERENCES rpg.events(id),
 principal uuid NOT NULL REFERENCES rpg.entities(id),assistant uuid NOT NULL UNIQUE REFERENCES rpg.entities(id),
 operation_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),revision bigint NOT NULL,
 profile_id uuid NOT NULL REFERENCES rpg.records(id),assistant_profile_id uuid NOT NULL REFERENCES rpg.records(id),
 introduction_id uuid NOT NULL UNIQUE REFERENCES rpg.records(id),recall_id uuid NOT NULL REFERENCES rpg.records(id),
 skill_id uuid NOT NULL REFERENCES rpg.records(id),context_id uuid NOT NULL REFERENCES rpg.records(id),ordinary_transfer uuid NOT NULL UNIQUE REFERENCES rpg_ledger.transfers(id),
 evidence jsonb NOT NULL,snapshots jsonb NOT NULL
);
CREATE FUNCTION tycoon.genesis_terms(v jsonb,p uuid,op uuid,rev bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE a uuid;rp rpg.records%ROWTYPE;ap rpg.records%ROWTYPE;intro rpg.records%ROWTYPE;k rpg.records%ROWTYPE;s rpg.records%ROWTYPE;oc rpg.records%ROWTYPE;
BEGIN
 PERFORM rpg.keys(v,ARRAY['principal','assistant','profile_id','assistant_profile_id','introduction_id','recall_id','skill_id','context_id','basis'],ARRAY['principal','assistant','profile_id','assistant_profile_id','introduction_id','recall_id','skill_id','context_id','basis']);
 PERFORM rpg.nonempty(v->>'basis');a:=(v->>'assistant')::uuid;
 PERFORM rpg.require(v->>'principal'=p::text AND a<>p AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=a AND e.type='tycoon.actor' AND NOT e.archived),'distinct actual assistant identity required');
 rp:=tycoon.private_record((v->>'profile_id')::uuid,'tycoon.character');
 ap:=tycoon.private_record((v->>'assistant_profile_id')::uuid,'tycoon.character');
 intro:=tycoon.private_record((v->>'introduction_id')::uuid,'tycoon.assistant_introduction');
 k:=tycoon.private_record((v->>'recall_id')::uuid,'tycoon.knowledge');
 s:=tycoon.private_record((v->>'skill_id')::uuid,'tycoon.skill');
 oc:=tycoon.private_record((v->>'context_id')::uuid,'tycoon.opening_context');
 PERFORM rpg.require(rp.entity_id=p AND ap.entity_id=a AND intro.entity_id=p AND k.entity_id=p AND s.entity_id=p AND oc.entity_id=p AND oc.revision=rev AND rp.revision=rev AND ap.revision=rev AND intro.revision=rev AND k.revision=rev AND s.revision=rev,'opening records must belong to actual new principals and revision');
 PERFORM rpg.require(rp.data->>'age'='21' AND rp.data->>'condition'='impaired' AND k.data->>'disclosed_tick'='0' AND k.data->>'confidence'='limited_conceptual_recall','opening ordinary impaired protagonist and limited recall required');
 PERFORM rpg.require(intro.data->>'assistant_id'=a::text AND intro.data->>'gender'='female' AND intro.data->'exceptionally_competent'='true'::jsonb AND intro.data->'loyal'='true'::jsonb AND intro.data->'independent_judgment'='true'::jsonb AND intro.data->'professional_identity_verified'='true'::jsonb AND intro.data->'mandate_inferred'='false'::jsonb AND intro.data->'personal_commitment_inferred'='false'::jsonb,'guaranteed independent loyal assistant, no inferred authority or personal commitments');
 PERFORM rpg.nonempty(intro.data->>'contact_route');PERFORM rpg.nonempty(intro.data->>'professional_scope');PERFORM rpg.nonempty(intro.data->>'basis');
 PERFORM rpg.require(oc.data->>'employment'='employed' AND oc.data->>'rent_status'='prepaid_current_period' AND oc.data->>'residence_type'='rented' AND oc.data->'resignation_inferred'='false'::jsonb AND oc.data->'confrontation_inferred'='false'::jsonb AND oc.data->>'workplace_id'<>oc.data->>'residence_id' AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=(oc.data->>'employer_id')::uuid AND e.type='tycoon.organization' AND NOT e.archived) AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=(oc.data->>'workplace_id')::uuid AND e.type='tycoon.place' AND NOT e.archived) AND EXISTS(SELECT 1 FROM rpg.entities e WHERE e.id=(oc.data->>'residence_id')::uuid AND e.type='tycoon.place' AND NOT e.archived),'actual ordinary employment, rented residence and paid current rent, no inferred protagonist decisions');
 PERFORM rpg.nonempty(oc.data->>'occupation');PERFORM rpg.nonempty(oc.data->>'basis');
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.skill_registry sr WHERE sr.id=s.id AND sr.principal=p AND sr.operation_id=op),'actual ordinary opening skill registry required');
 RETURN jsonb_build_object('profile',to_jsonb(rp),'assistant_profile',to_jsonb(ap),'introduction',to_jsonb(intro),'recall',to_jsonb(k),'skill',to_jsonb(s),'context',to_jsonb(oc));
END $$;
CREATE FUNCTION tycoon.finish_genesis(ctx jsonb,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.events%ROWTYPE;v jsonb;p uuid;op uuid:=(ctx->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;tr tycoon.treasury%ROWTYPE;tid uuid;snap jsonb;
BEGIN
 PERFORM tycoon.guard(ctx,'tycoon.finish_genesis');PERFORM rpg.keys(d,ARRAY['fact_id'],ARRAY['fact_id']);
 PERFORM rpg.require(rpg.uint(ctx->'tick')=0 AND (ctx#>'{authorization,scopes}')?'tycoon.genesis' AND (SELECT tick FROM rpg.installation)=0 AND NOT EXISTS(SELECT 1 FROM tycoon.genesis_receipt),'explicit one-time zero-time genesis required');
 SELECT principal INTO STRICT p FROM tycoon.authority WHERE operation_id=op;
 SELECT * INTO STRICT f FROM rpg.events WHERE id=(d->>'fact_id')::uuid AND type='tycoon.genesis_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=0;
 v:=f.data;snap:=tycoon.genesis_terms(v,p,op,rev);
 SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency='CR' AND operation_id=op;
 PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.origin WHERE principal=p AND operation_id=op AND anchor='2146-05-09 16:40:00'::timestamp) AND EXISTS(SELECT 1 FROM tycoon.progress_origin WHERE principal=p AND operation_id=op AND attributes='{"STR":"91","AGI":"96","CON":"89","INT":"111","COM":"105","PER":"101","SPI":"108","CHA":"92","LUCK":"100"}'::jsonb) AND EXISTS(SELECT 1 FROM tycoon.opening_grant WHERE principal=p AND operation_id=op) AND (SELECT count(*) FROM tycoon.reward_grant g JOIN tycoon.entitlement e ON e.id=g.credit_id WHERE g.operation_id=op AND e.operation_id=op AND e.source_kind='awakening' AND e.class='standard' AND e.principal=p)=9 AND (SELECT count(*) FROM rpg.draws WHERE operation_id=op)=27,'atomic canonical origins, cash and nine genuine awakening draws required');
 PERFORM rpg.require(tycoon.balance(tr.beneficiary)=100000 AND NOT EXISTS(SELECT 1 FROM tycoon.control) AND NOT EXISTS(SELECT 1 FROM tycoon.equity_step) AND NOT EXISTS(SELECT 1 FROM tycoon.control_change) AND NOT EXISTS(SELECT 1 FROM tycoon.progress_entry) AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_step) AND NOT EXISTS(SELECT 1 FROM tycoon.cultivation_method) AND NOT EXISTS(SELECT 1 FROM rpg.records WHERE type='tycoon.mandate') AND NOT EXISTS(SELECT 1 FROM tycoon.day_receipt),'no inferred wealth, power, mandate or elapsed day at opening');
 tid:=tycoon.transfer(ctx,f.id,'ordinary-opening-balance',tr.issuer,tr.beneficiary,12600);
 INSERT INTO tycoon.genesis_receipt VALUES(true,f.id,p,(v->>'assistant')::uuid,op,rev,(v->>'profile_id')::uuid,(v->>'assistant_profile_id')::uuid,(v->>'introduction_id')::uuid,(v->>'recall_id')::uuid,(v->>'skill_id')::uuid,(v->>'context_id')::uuid,tid,v,snap);
 RETURN jsonb_build_object('status','awakening_initialized','reward_deliveries','pending','assistant_introduction','available');
END $$;
CREATE FUNCTION tycoon.genesis_transfer_link(op uuid,tid uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM tycoon.genesis_receipt WHERE operation_id=op AND ordinary_transfer=tid)
$$;
CREATE FUNCTION tycoon.genesis_verify(ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE op uuid:=(args->>'request_id')::uuid;rev bigint:=(ctx->>'revision')::bigint;req jsonb;g tycoon.genesis_receipt%ROWTYPE;f rpg.events%ROWTYPE;tr tycoon.treasury%ROWTYPE;a rpg_ledger.transfers%ROWTYPE;
BEGIN
 SELECT request INTO STRICT req FROM rpg.operations WHERE id=op;
 FOR g IN SELECT * FROM tycoon.genesis_receipt WHERE operation_id=op LOOP
  SELECT * INTO STRICT f FROM rpg.events WHERE id=g.id AND type='tycoon.genesis_fact' AND visibility='private' AND operation_id=op AND revision=rev AND tick=0;
  SELECT * INTO STRICT tr FROM tycoon.treasury WHERE currency='CR' AND operation_id=op;
  SELECT * INTO STRICT a FROM rpg_ledger.transfers WHERE id=g.ordinary_transfer;
  PERFORM rpg.require(g.revision=rev AND g.evidence=f.data AND g.snapshots=tycoon.genesis_terms(f.data,g.principal,op,rev) AND g.assistant::text=f.data->>'assistant' AND g.profile_id::text=f.data->>'profile_id' AND g.assistant_profile_id::text=f.data->>'assistant_profile_id' AND g.introduction_id::text=f.data->>'introduction_id' AND g.recall_id::text=f.data->>'recall_id' AND g.skill_id::text=f.data->>'skill_id' AND g.context_id::text=f.data->>'context_id' AND req#>'{authorization,scopes}'?'tycoon.genesis' AND req->>'target_tick'='0' AND req#>>'{effects,0,tick}'='0' AND req->'effects'->(jsonb_array_length(req->'effects')-1)->>'action'='tycoon.finish_genesis','genesis identity, evidence and final action mismatch');
  PERFORM rpg.require(a.id=tycoon.id_for(g.id,'ordinary-opening-balance') AND a.operation_id=op AND a.revision=rev AND a.tick=0 AND a.debit=tr.issuer AND a.credit=tr.beneficiary AND a.denomination='CR' AND a.amount=12600 AND EXISTS(SELECT 1 FROM tycoon.authority WHERE principal=g.principal AND operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.origin WHERE principal=g.principal AND operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.progress_origin WHERE principal=g.principal AND operation_id=op) AND EXISTS(SELECT 1 FROM tycoon.opening_grant WHERE principal=g.principal AND operation_id=op) AND (SELECT count(*) FROM tycoon.reward_grant WHERE operation_id=op)=9 AND (SELECT count(*) FROM rpg.draws WHERE operation_id=op)=27 AND (SELECT count(*) FROM rpg_ledger.transfers WHERE operation_id=op)=2,'genesis actual funding and complete atomic draw receipt mismatch');
 END LOOP;
 PERFORM rpg.require((SELECT count(*) FROM tycoon.genesis_receipt WHERE operation_id=op)=(SELECT count(*) FROM jsonb_array_elements(req->'effects') e WHERE e->>'action'='tycoon.finish_genesis'),'genesis action coverage mismatch');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.records r WHERE r.type IN('tycoon.assistant_introduction','tycoon.opening_context') AND r.revision=rev AND NOT EXISTS(SELECT 1 FROM tycoon.genesis_receipt g2 WHERE r.id IN(g2.introduction_id,g2.context_id) AND g2.operation_id=op)),'unlinked guaranteed assistant introduction');
 -- Strict genesis profile is opt-in for synthetic opening; ordinary legacy module fixtures remain isolated.
 IF (SELECT config#>>'{modules,tycoon,config,genesis_required}' FROM rpg.installation)='true' THEN
  PERFORM rpg.require(EXISTS(SELECT 1 FROM tycoon.genesis_receipt) OR (NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM tycoon.authority)),'strict candidate opening must be complete in first state operation');
 END IF;
 RETURN jsonb_build_object('status','ok','genesis',rpg.digest((SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM tycoon.genesis_receipt x WHERE operation_id=op)));
END $$;
CREATE FUNCTION tycoon.read_opening(i uuid,rev bigint,epoch bigint,cfg text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE;g tycoon.genesis_receipt%ROWTYPE;pending bigint;
BEGIN
 f:=tycoon.read_context(i,rev,epoch,cfg);SELECT * INTO g FROM tycoon.genesis_receipt;
 IF NOT FOUND THEN RETURN jsonb_build_object('revision',f.revision::text,'status','not_initialized');END IF;
 SELECT count(*) INTO pending FROM tycoon.reward_grant rg JOIN tycoon.entitlement e ON e.id=rg.credit_id WHERE e.source_kind='awakening' AND (SELECT count(*) FROM tycoon.reward_delivery rd WHERE rd.credit_id=rg.credit_id)<rg.quantity;
 RETURN jsonb_build_object('revision',f.revision::text,'status','initialized','opening_tick','0','awakening_draws',9,'undelivered_awakening_draws',pending,'ordinary_context',jsonb_build_object('employment',g.snapshots#>>'{context,data,employment}','occupation',g.snapshots#>>'{context,data,occupation}','residence_type',g.snapshots#>>'{context,data,residence_type}','rent_status',g.snapshots#>>'{context,data,rent_status}'),'assistant',jsonb_build_object('display_name',g.snapshots#>>'{assistant_profile,data,display_name}','professional_scope',g.snapshots#>>'{introduction,data,professional_scope}','contact_route',g.snapshots#>>'{introduction,data,contact_route}'));
END $$;
ALTER TABLE tycoon.genesis_receipt ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON tycoon.genesis_receipt FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
INSERT INTO rpg.handlers VALUES ('tycoon.finish_genesis','tycoon','tycoon.finish_genesis(jsonb,jsonb)');
REVOKE ALL ON ALL TABLES IN SCHEMA tycoon FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA tycoon FROM PUBLIC;
