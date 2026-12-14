-- Private generic validation and configuration helpers.
CREATE FUNCTION rpg.digest(p jsonb) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT encode(sha256(convert_to(p::text,'UTF8')),'hex')
$$;
CREATE FUNCTION rpg.require(ok boolean, msg text) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION '%',msg USING ERRCODE='22023'; END IF; END $$;
CREATE FUNCTION rpg.keys(p jsonb, allowed text[], required text[] DEFAULT '{}') RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(jsonb_typeof(p)='object','expected object');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_object_keys(p) k WHERE NOT(k=ANY(allowed))) AND p ?& required,'unknown or missing field');
END $$;
CREATE FUNCTION rpg.uint(p jsonb) RETURNS bigint LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
BEGIN
 PERFORM rpg.require(jsonb_typeof(p)='string' AND p#>>'{}' ~ '^(0|[1-9][0-9]*)$','expected exact unsigned integer string');
 RETURN (p#>>'{}')::bigint;
END $$;
CREATE FUNCTION rpg.nonempty(p text) RETURNS text LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN PERFORM rpg.require(length(btrim(p))>0,'expected nonempty text'); RETURN p; END $$;
CREATE FUNCTION rpg.text_array(p jsonb) RETURNS text[] LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE a text[];
BEGIN
 PERFORM rpg.require(jsonb_typeof(p)='array','expected array');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p) x WHERE jsonb_typeof(x)<>'string'),'expected string array');
 SELECT coalesce(array_agg(x),'{}') INTO a FROM jsonb_array_elements_text(p) x;
 PERFORM rpg.require(cardinality(a)=(SELECT count(DISTINCT x) FROM unnest(a) x),'duplicate array value');
 RETURN a;
END $$;
CREATE FUNCTION rpg.check_type(k text,n text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s jsonb;
BEGIN SELECT spec INTO STRICT s FROM rpg.types WHERE kind=k AND name=n; RETURN s; END $$;
CREATE FUNCTION rpg.validate_data(k text,n text,d jsonb) RETURNS void LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE s jsonb; v record; actual text;
BEGIN
 s:=rpg.check_type(k,n); PERFORM rpg.require(jsonb_typeof(d)='object','data must be an object');
 PERFORM rpg.require(d ?& rpg.text_array(coalesce(s->'required','[]')),'required data field missing');
 FOR v IN SELECT key,value #>> '{}' AS typ FROM jsonb_each(coalesce(s->'fields','{}')) LOOP
  IF d?v.key THEN
   actual:=jsonb_typeof(d->v.key);
   PERFORM rpg.require(actual=v.typ OR (v.typ='integer' AND actual='number' AND d->>v.key ~ '^-?[0-9]+$'),'data field type mismatch: '||v.key);
  END IF;
 END LOOP;
 IF coalesce((s->>'allow_extra')::boolean,false)=false THEN
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_object_keys(d) x WHERE NOT(coalesce(s->'fields','{}')?x)),'unregistered data field');
 END IF;
END $$;
CREATE FUNCTION rpg.call_module(fn regprocedure,ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f record; result jsonb;
BEGIN
 SELECT n.nspname,p.proname,p.proargtypes,p.prorettype,p.prokind,p.prosecdef INTO STRICT f FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE p.oid=fn::oid;
 PERFORM rpg.require(f.proargtypes='3802 3802'::oidvector AND f.prorettype='jsonb'::regtype AND f.prokind='f' AND NOT f.prosecdef,'incompatible module signature');
 EXECUTE format('SELECT %I.%I($1,$2)',f.nspname,f.proname) INTO result USING ctx,args;
 PERFORM rpg.require(jsonb_typeof(result)='object','invalid module result'); RETURN result;
END $$;
CREATE FUNCTION rpg.initialize(i uuid,c jsonb,auth text) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE t jsonb; m record; s jsonb; n text; f record; fields text[]; req text[]; pub text[];
BEGIN
 LOCK TABLE rpg.installation IN EXCLUSIVE MODE;
 PERFORM rpg.require(i IS NOT NULL AND NOT EXISTS(SELECT 1 FROM rpg.installation),'installation already initialized or invalid');
 PERFORM rpg.nonempty(auth);
 PERFORM rpg.keys(c,ARRAY['canon_version','types','modules','streams','clock_unit','context_profile'],ARRAY['canon_version','types','modules','streams','clock_unit']);
 PERFORM rpg.nonempty(c->>'canon_version'); PERFORM rpg.nonempty(c->>'clock_unit');
 PERFORM rpg.require(jsonb_typeof(c->'types')='array' AND jsonb_typeof(c->'modules')='object','invalid manifest');
 FOR t IN SELECT * FROM jsonb_array_elements(c->'types') LOOP
  PERFORM rpg.keys(t,ARRAY['kind','name','schema_version','scope','fields','required','allow_extra','player_fields'],ARRAY['kind','name','schema_version','fields']);
  PERFORM rpg.require(jsonb_typeof(t->'schema_version')='number' AND (t->>'schema_version') ~ '^[1-9][0-9]*$' AND jsonb_typeof(t->'fields')='object','invalid type schema');
  IF t->>'kind'='record' THEN PERFORM rpg.require(t->>'scope' IN ('entity','global'),'record scope required'); END IF;
  IF t?'allow_extra' THEN PERFORM rpg.require(jsonb_typeof(t->'allow_extra')='boolean','invalid allow_extra'); END IF;
  SELECT coalesce(array_agg(key),'{}') INTO fields FROM jsonb_each(t->'fields');
  PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM jsonb_each_text(t->'fields') x WHERE x.value NOT IN ('string','number','integer','object','array','boolean','null')),'unsupported field type');
  req:=rpg.text_array(coalesce(t->'required','[]')); pub:=rpg.text_array(coalesce(t->'player_fields','[]'));
  PERFORM rpg.require(fields@>req AND fields@>pub,'schema fields missing');
  INSERT INTO rpg.types(kind,name,spec) VALUES(t->>'kind',t->>'name',t-ARRAY['kind','name']);
 END LOOP;
 FOR m IN SELECT key,value FROM jsonb_each(c->'modules') LOOP
  PERFORM rpg.keys(m.value,ARRAY['version','config'],ARRAY['version','config']);
  SELECT * INTO STRICT f FROM rpg.modules WHERE name=m.key AND version=m.value->>'version';
  s:=rpg.call_module(f.validator::regprocedure,jsonb_build_object('phase','initialize','installation_id',i),m.value->'config');
  PERFORM rpg.require(s->>'status'='ok','module configuration rejected');
 END LOOP;
 FOREACH n IN ARRAY rpg.text_array(c->'streams') LOOP
  INSERT INTO rpg.streams(name,algorithm,secret) VALUES(n,'hmac-sha256-v1',sha256(uuid_send(gen_random_uuid())||uuid_send(gen_random_uuid())));
 END LOOP;
 INSERT INTO rpg.installation(id,core_version,interface_version,lifecycle,config,config_digest,canon_version)
 VALUES(i,'0.1.0-dev',1,'design',c,rpg.digest(c),c->>'canon_version');
 INSERT INTO rpg.administrative_history VALUES(gen_random_uuid(),'initialize',auth,'{}',jsonb_build_object('id',i,'config_digest',rpg.digest(c)),clock_timestamp());
 RETURN jsonb_build_object('installation_id',i,'config_digest',rpg.digest(c),'lifecycle','design','revision','0','context_epoch','0');
END $$;
CREATE FUNCTION rpg.set_lifecycle(i uuid,rev bigint,epoch bigint,from_state text,to_state text,auth text,request_id uuid) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; a rpg.administrative_history%ROWTYPE; result jsonb;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i FOR UPDATE;
 SELECT * INTO a FROM rpg.administrative_history WHERE id=request_id;
 IF FOUND THEN
  PERFORM rpg.require(a.action='lifecycle' AND a.authorization_ref=auth AND a.before_state=jsonb_build_object('lifecycle',from_state,'revision',rev::text,'context_epoch',epoch::text) AND a.after_state->>'lifecycle'=to_state,'administrative ID collision');
  RETURN a.after_state;
 END IF;
 PERFORM rpg.require(f.revision=rev AND f.context_epoch=epoch AND f.lifecycle=from_state AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending'),'lifecycle context conflict');
 PERFORM rpg.require((from_state='design' AND to_state IN ('testing','active','ended')) OR (from_state='testing' AND to_state='ended') OR (from_state='active' AND to_state IN ('paused','ended')) OR (from_state='paused' AND to_state IN ('active','ended')),'invalid lifecycle transition');
 PERFORM rpg.nonempty(auth);
 UPDATE rpg.installation SET lifecycle=to_state,context_epoch=context_epoch+1 WHERE id=i;
 result:=jsonb_build_object('lifecycle',to_state,'revision',rev::text,'tick',f.tick::text,'context_epoch',(epoch+1)::text);
 INSERT INTO rpg.administrative_history VALUES(request_id,'lifecycle',auth,jsonb_build_object('lifecycle',from_state,'revision',rev::text,'context_epoch',epoch::text),result,clock_timestamp());
 RETURN result;
END $$;
-- Only metadata/canon adoption in this release. Changes to schema/module/clock semantics
-- need a reviewed migration; never reinterpret existing records by replacing the manifest.
CREATE FUNCTION rpg.adopt_config(i uuid,rev bigint,epoch bigint,prior_digest text,new_config jsonb,auth text,request_id uuid) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE f rpg.installation%ROWTYPE; prior rpg.administrative_history%ROWTYPE; result jsonb; before_marker jsonb;
BEGIN
 SELECT * INTO STRICT f FROM rpg.installation WHERE id=i FOR UPDATE;
 PERFORM rpg.nonempty(auth);
 before_marker:=jsonb_build_object('revision',rev::text,'context_epoch',epoch::text,'config_digest',prior_digest);
 SELECT * INTO prior FROM rpg.administrative_history WHERE id=request_id;
 IF FOUND THEN
  PERFORM rpg.require(prior.action='adopt_config' AND prior.authorization_ref=auth AND prior.before_state->'context'=before_marker AND prior.after_state->'config'=new_config,'administrative ID collision');
  RETURN prior.after_state;
 END IF;
 PERFORM rpg.require(f.revision=rev AND f.context_epoch=epoch AND f.config_digest=prior_digest AND f.lifecycle IN ('design','paused','testing') AND NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending'),'configuration context conflict');
 PERFORM rpg.require(jsonb_typeof(new_config)='object' AND (new_config-ARRAY['canon_version','context_profile'])=(f.config-ARRAY['canon_version','context_profile']),'configuration change requires reviewed migration');
 PERFORM rpg.require(jsonb_typeof(new_config->'canon_version')='string','invalid canon version');
 PERFORM rpg.nonempty(new_config->>'canon_version');
 IF new_config?'context_profile' THEN PERFORM rpg.require(jsonb_typeof(new_config->'context_profile')='object','invalid context profile'); END IF;
 PERFORM rpg.require(new_config<>f.config,'configuration unchanged');
 UPDATE rpg.installation SET config=new_config,config_digest=rpg.digest(new_config),canon_version=new_config->>'canon_version',context_epoch=context_epoch+1 WHERE id=i;
 result:=jsonb_build_object('status','adopted','revision',rev::text,'tick',f.tick::text,'context_epoch',(epoch+1)::text,'config_digest',rpg.digest(new_config),'config',new_config);
 INSERT INTO rpg.administrative_history VALUES(request_id,'adopt_config',auth,jsonb_build_object('context',before_marker,'config',f.config),result,clock_timestamp());
 RETURN result;
END $$;
-- HMAC-SHA-256, 32-byte secret; standard 64-byte block, deterministic input.
CREATE FUNCTION rpg.hmac256(k bytea,m bytea) RETURNS bytea LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE inner_pad bytea:=decode(repeat('36',64),'hex'); outer_pad bytea:=decode(repeat('5c',64),'hex'); j integer;
BEGIN
 PERFORM rpg.require(octet_length(k)=32,'invalid RNG key');
 FOR j IN 0..31 LOOP
  inner_pad:=set_byte(inner_pad,j,get_byte(inner_pad,j)#get_byte(k,j));
  outer_pad:=set_byte(outer_pad,j,get_byte(outer_pad,j)#get_byte(k,j));
 END LOOP;
 RETURN sha256(outer_pad||sha256(inner_pad||m));
END $$;
CREATE FUNCTION rpg.draw(op uuid,d uuid,stream_name text,purpose_text text,bound bigint,digest_text text) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE s rpg.streams%ROWTYPE; a integer:=0; h bytea; n bigint; cutoff bigint;
BEGIN
 PERFORM rpg.require(bound BETWEEN 1 AND 4294967296,'invalid RNG range');
 PERFORM rpg.nonempty(purpose_text);
 SELECT * INTO STRICT s FROM rpg.streams WHERE name=stream_name FOR UPDATE;
 cutoff:=4294967296-(4294967296%bound);
 LOOP
  h:=rpg.hmac256(s.secret,convert_to(jsonb_build_array(s.algorithm,s.name,s.next_index::text,a)::text,'UTF8'));
  n:=get_byte(h,0)::bigint*16777216+get_byte(h,1)::bigint*65536+get_byte(h,2)::bigint*256+get_byte(h,3);
  a:=a+1; EXIT WHEN n<cutoff;
  PERFORM rpg.require(a<1024,'RNG rejection limit');
 END LOOP;
 INSERT INTO rpg.draws VALUES(d,op,s.name,s.next_index,s.algorithm,purpose_text,bound,n%bound,a,digest_text);
 UPDATE rpg.streams SET next_index=next_index+1 WHERE name=s.name;
 RETURN jsonb_build_object('kind','draw','id',d,'stream',s.name,'index',s.next_index::text,'result',(n%bound)::text,'upper_bound',bound::text,'attempts',a);
END $$;
CREATE FUNCTION rpg.module_action(action_name text,ctx jsonb,args jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE h record; c jsonb; result jsonb;
BEGIN
 SELECT config INTO STRICT c FROM rpg.installation;
 SELECT a.handler,a.module,m.version INTO STRICT h FROM rpg.handlers a JOIN rpg.modules m ON m.name=a.module WHERE a.action=action_name;
 PERFORM rpg.require(c->'modules'->h.module->>'version'=h.version,'module not enabled');
 result:=rpg.call_module(h.handler::regprocedure,ctx||jsonb_build_object('module_config',c->'modules'->h.module->'config','action',action_name),args);
 RETURN jsonb_build_object('kind','module','module',h.module,'action',action_name,'result',result);
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rpg FROM PUBLIC;
