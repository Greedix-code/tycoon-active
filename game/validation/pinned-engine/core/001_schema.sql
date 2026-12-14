-- Fresh isolated installation, PostgreSQL 15+. Run in a transaction as trusted owner.
CREATE SCHEMA rpg;
REVOKE ALL ON SCHEMA rpg FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA rpg REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA rpg REVOKE ALL ON TABLES FROM PUBLIC;
CREATE TABLE rpg.installation (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 id uuid NOT NULL UNIQUE, core_version text NOT NULL CHECK(core_version='0.1.0-dev'),
 interface_version integer NOT NULL CHECK(interface_version=1),
 lifecycle text NOT NULL CHECK(lifecycle IN ('design','testing','active','paused','ended')),
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 context_epoch bigint NOT NULL DEFAULT 0 CHECK(context_epoch>=0),
 tick bigint NOT NULL DEFAULT 0 CHECK(tick>=0),
 config jsonb NOT NULL CHECK(jsonb_typeof(config)='object'),
 config_digest text NOT NULL CHECK(config_digest ~ '^[a-f0-9]{64}$'),
 canon_version text NOT NULL CHECK(length(canon_version)>0)
);
CREATE TABLE rpg.types (
 kind text NOT NULL CHECK(kind IN ('entity','record','event','task')),
 name text NOT NULL CHECK(name ~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$' AND name !~ '^core\.'),
 spec jsonb NOT NULL CHECK(jsonb_typeof(spec)='object'),
 PRIMARY KEY(kind,name)
);
CREATE TABLE rpg.entities (
 id uuid PRIMARY KEY, type text NOT NULL, type_kind text GENERATED ALWAYS AS ('entity') STORED,
 label text NOT NULL CHECK(length(btrim(label))>0),
 visibility text NOT NULL CHECK(visibility IN ('private','player')),
 revision bigint NOT NULL CHECK(revision>0),
 archived boolean NOT NULL DEFAULT false,
 FOREIGN KEY(type_kind,type) REFERENCES rpg.types(kind,name)
);
CREATE TABLE rpg.records (
 id uuid PRIMARY KEY, entity_id uuid REFERENCES rpg.entities(id),
 type text NOT NULL, type_kind text GENERATED ALWAYS AS ('record') STORED,
 schema_version integer NOT NULL CHECK(schema_version>0),
 data jsonb NOT NULL CHECK(jsonb_typeof(data)='object'),
 visibility text NOT NULL CHECK(visibility IN ('private','player')),
 revision bigint NOT NULL CHECK(revision>0), archived boolean NOT NULL DEFAULT false,
 FOREIGN KEY(type_kind,type) REFERENCES rpg.types(kind,name)
);
CREATE INDEX records_entity_type ON rpg.records(entity_id,type);
CREATE TABLE rpg.operations (
 id uuid PRIMARY KEY, request jsonb NOT NULL CHECK(jsonb_typeof(request)='object'),
 request_hash text NOT NULL, base_revision bigint NOT NULL CHECK(base_revision>=0),
 status text NOT NULL CHECK(status IN ('pending','committed','canceled','superseded')),
 committed_revision bigint UNIQUE, receipt jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK ((status='committed')=(committed_revision IS NOT NULL)),
 CHECK (committed_revision IS NULL OR committed_revision=base_revision+1)
);
CREATE UNIQUE INDEX one_pending ON rpg.operations ((true)) WHERE status='pending';
CREATE TABLE rpg.events (
 id uuid PRIMARY KEY, operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 revision bigint NOT NULL CHECK(revision>0), tick bigint NOT NULL CHECK(tick>=0),
 type text NOT NULL, visibility text NOT NULL CHECK(visibility IN ('private','player')),
 data jsonb NOT NULL CHECK(jsonb_typeof(data)='object')
);
CREATE INDEX events_revision ON rpg.events(revision,tick);
CREATE TABLE rpg.tasks (
 id uuid PRIMARY KEY, type text NOT NULL, type_kind text GENERATED ALWAYS AS ('task') STORED,
 owner_id uuid REFERENCES rpg.entities(id),
 due_tick bigint NOT NULL CHECK(due_tick>=0), priority integer NOT NULL DEFAULT 0,
 status text NOT NULL CHECK(status IN ('scheduled','resolved','canceled')),
 dependencies uuid[] NOT NULL DEFAULT '{}', mandate text NOT NULL CHECK(length(btrim(mandate))>0),
 mode text NOT NULL CHECK(mode IN ('gm','module')),
 action text, arguments jsonb NOT NULL DEFAULT '{}' CHECK(jsonb_typeof(arguments)='object'),
 visibility text NOT NULL CHECK(visibility IN ('private','player')),
 data jsonb NOT NULL CHECK(jsonb_typeof(data)='object'),
 revision bigint NOT NULL CHECK(revision>0), resolution jsonb,
 CHECK((mode='module')=(action IS NOT NULL)),
 FOREIGN KEY(type_kind,type) REFERENCES rpg.types(kind,name)
);
CREATE INDEX tasks_due ON rpg.tasks(due_tick,priority,id) WHERE status='scheduled';
CREATE TABLE rpg.streams (
 name text PRIMARY KEY CHECK(name ~ '^[a-z][a-z0-9_.-]*$'),
 algorithm text NOT NULL CHECK(algorithm='hmac-sha256-v1'),
 secret bytea NOT NULL CHECK(octet_length(secret)=32),
 next_index bigint NOT NULL DEFAULT 0 CHECK(next_index>=0)
);
CREATE TABLE rpg.draws (
 id uuid PRIMARY KEY, operation_id uuid NOT NULL REFERENCES rpg.operations(id),
 stream text NOT NULL REFERENCES rpg.streams(name), draw_index bigint NOT NULL CHECK(draw_index>=0),
 algorithm text NOT NULL, purpose text NOT NULL CHECK(length(btrim(purpose))>0),
 upper_bound bigint NOT NULL CHECK(upper_bound BETWEEN 1 AND 4294967296),
 result bigint NOT NULL CHECK(result>=0 AND result<upper_bound),
 attempts integer NOT NULL CHECK(attempts>0), config_digest text NOT NULL,
 UNIQUE(stream,draw_index)
);
-- Registry populated only by trusted, reviewed module installation SQL, never a game pack.
CREATE TABLE rpg.modules (
 name text PRIMARY KEY CHECK(name ~ '^[a-z][a-z0-9_]*$'), version text NOT NULL,
 validator text NOT NULL CHECK (validator ~ '^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*\(jsonb,jsonb\)$'), verifier text NOT NULL CHECK (verifier ~ '^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*\(jsonb,jsonb\)$')
);
CREATE TABLE rpg.handlers (
 action text PRIMARY KEY, module text NOT NULL REFERENCES rpg.modules(name),
 handler text NOT NULL CHECK (handler ~ '^[a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*\(jsonb,jsonb\)$'),
 CHECK(action ~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$' AND action !~ '^core\.')
);
CREATE TABLE rpg.recovery (
 id uuid PRIMARY KEY, original_id uuid NOT NULL UNIQUE REFERENCES rpg.operations(id),
 replacement_id uuid UNIQUE REFERENCES rpg.operations(id), reason text NOT NULL,
 authorization_ref text NOT NULL, old_hash text NOT NULL, new_hash text, recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE rpg.administrative_history (
 id uuid PRIMARY KEY, action text NOT NULL, authorization_ref text NOT NULL,
 before_state jsonb NOT NULL, after_state jsonb NOT NULL, recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE rpg.checkpoints (
 id uuid PRIMARY KEY, installation_id uuid NOT NULL, revision bigint NOT NULL, tick bigint NOT NULL,
 config_digest text NOT NULL, core_version text NOT NULL, evidence jsonb NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE FUNCTION rpg.reject_mutation() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN RAISE EXCEPTION 'immutable history'; END $$;
CREATE FUNCTION rpg.guard_operation_update() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF TG_OP<>'UPDATE' THEN RAISE EXCEPTION 'immutable operation'; END IF;
 IF OLD.status<>'pending' OR NEW.status NOT IN ('committed','canceled','superseded')
 OR (to_jsonb(OLD)-ARRAY['status','committed_revision','receipt']) IS DISTINCT FROM (to_jsonb(NEW)-ARRAY['status','committed_revision','receipt'])
 THEN RAISE EXCEPTION 'invalid operation transition'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER operations_guard BEFORE UPDATE OR DELETE ON rpg.operations FOR EACH ROW EXECUTE FUNCTION rpg.guard_operation_update();
CREATE TRIGGER operations_no_truncate BEFORE TRUNCATE ON rpg.operations FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation();
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['events','draws','recovery','administrative_history','checkpoints'] LOOP
 EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON rpg.%I FOR EACH STATEMENT EXECUTE FUNCTION rpg.reject_mutation()',t);
 END LOOP;
 FOR t IN SELECT tablename FROM pg_tables WHERE schemaname='rpg' LOOP
 EXECUTE format('ALTER TABLE rpg.%I ENABLE ROW LEVEL SECURITY',t);
 END LOOP;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA rpg FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA rpg FROM PUBLIC;
