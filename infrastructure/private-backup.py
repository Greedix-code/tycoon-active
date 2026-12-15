#!/usr/bin/env python3
"""Native read-only Tycoon II capture, private Drive retention, retrieval and isolated restore."""
import configparser, hashlib, json, os, pathlib, subprocess, ssl, tempfile, uuid, zipfile, base64
from datetime import datetime, timezone
from urllib.parse import urlsplit, unquote

PROJECT = "exfhctmfpdmgegauczga"
INSTALLATION = "c475be97-d438-421b-b09f-26c627cd07e3"
FOLDER = "1N6fm26P9l0b8gb74ls3Cx0HJ24ZDDzU_"
CANON = "c142a1b93ed3de9ffc36298c738766effc993825"
CONFIG = "51096d9a1329baadf81ae9a55d904fb3bf5036151a05708529e1b63adaa85988"
ROOT = pathlib.Path(__file__).resolve().parents[1]
IDENTITY = """
SELECT jsonb_build_object('id',id,'lifecycle',lifecycle,'revision',revision,'tick',tick,'epoch',context_epoch,
 'config_digest',config_digest,'actual_config_digest',rpg.digest(config),'canon_version',canon_version,
 'core_version',core_version,'interface_version',interface_version,
 'server_major',current_setting('server_version_num')::int/10000,
 'installations',(SELECT count(*) FROM rpg.installation),
 'pending',(SELECT count(*) FROM rpg.operations WHERE status='pending'),
 'entities',(SELECT count(*) FROM rpg.entities),
 'operations',(SELECT count(*) FROM rpg.operations),
 'draws',(SELECT count(*) FROM rpg.draws)) FROM rpg.installation;
"""
ACL = """
SELECT jsonb_build_object(
 'tables_without_rls',(SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon') AND c.relkind='r' AND NOT c.relrowsecurity),
 'definers',(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon') AND p.prosecdef),
 'roles',(SELECT jsonb_agg(jsonb_build_object('role',rolname,
 'usage',has_schema_privilege(rolname,'rpg','USAGE') OR has_schema_privilege(rolname,'rpg_ledger','USAGE') OR has_schema_privilege(rolname,'tycoon','USAGE'),
 'table_grants',(SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon') AND c.relkind IN ('r','v') AND has_table_privilege(rolname,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')),
 'routine_grants',(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon') AND has_function_privilege(rolname,p.oid,'EXECUTE'))) ORDER BY rolname COLLATE "C")
 FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role')));
"""

# All runtime tables (including stream state, static catalogs, administrative history,
# ledger and campaign tables) and identity sequences. Only hashes leave the DB.
FINGERPRINT = r"""
SELECT format('SELECT %L || ''|'' || rpg.digest(coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text COLLATE "C"),''[]''::jsonb)) FROM %I.%I x;',schemaname||'.'||tablename,schemaname,tablename)
FROM pg_tables WHERE schemaname IN ('rpg','rpg_ledger','tycoon') ORDER BY schemaname COLLATE "C",tablename COLLATE "C"
\gexec
-- Sequences are not composite row types. pg_dump preserves last_value and is_called,
-- not the internal WAL preallocation counter log_cnt.
SELECT format('SELECT %L || ''|'' || rpg.digest(jsonb_build_object(''last_value'',last_value,''is_called'',is_called)) FROM %I.%I;',schemaname||'.'||sequencename,schemaname,sequencename)
FROM pg_sequences WHERE schemaname IN ('rpg','rpg_ledger','tycoon') ORDER BY schemaname COLLATE "C",sequencename COLLATE "C"
\gexec
SELECT 'routine-definitions|'||rpg.digest(jsonb_agg(jsonb_build_object('name',n.nspname||'.'||p.proname,'args',pg_get_function_identity_arguments(p.oid),'definition',pg_get_functiondef(p.oid)) ORDER BY n.nspname COLLATE "C",p.proname COLLATE "C",pg_get_function_identity_arguments(p.oid) COLLATE "C"))
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon') AND p.prokind IN ('f','p');
SELECT 'constraints|'||rpg.digest(jsonb_agg(jsonb_build_object('table',n.nspname||'.'||c.relname,'name',k.conname,'definition',pg_get_constraintdef(k.oid)) ORDER BY n.nspname COLLATE "C",c.relname COLLATE "C",k.conname COLLATE "C"))
FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon');
SELECT 'triggers|'||rpg.digest(jsonb_agg(jsonb_build_object('table',n.nspname||'.'||c.relname,'name',t.tgname,'definition',pg_get_triggerdef(t.oid),'enabled',t.tgenabled) ORDER BY n.nspname COLLATE "C",c.relname COLLATE "C",t.tgname COLLATE "C"))
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('rpg','rpg_ledger','tycoon') AND NOT t.tgisinternal;
"""
def connection(value, raw_password=None):
    try:
        u = urlsplit(value)
        host = u.hostname or ""
        username = unquote(u.username or "")
        password = raw_password if raw_password else unquote(u.password or "")
        if u.scheme not in ("postgres", "postgresql") or u.port != 5432 or u.path != "/postgres" or not password or u.fragment:
            raise ValueError()
        if not ((host == f"db.{PROJECT}.supabase.co" and username == "postgres") or
                (host.endswith(".pooler.supabase.com") and username == f"postgres.{PROJECT}")):
            raise ValueError()
    except (TypeError, ValueError):
        raise RuntimeError("Connection must target the authorized Tycoon Game II project, direct or session pooler on port 5432") from None
    # Do not accept connection options from supplied URL; enforce TLS identity verification.
    return dict(PGHOST=host, PGPORT="5432", PGUSER=username, PGPASSWORD=password,
                PGDATABASE="postgres", PGSSLMODE="verify-full", PGSSLROOTCERT="system",
                PGCONNECT_TIMEOUT="15", PGAPPNAME="tycoon_ii_private_backup", PGOPTIONS="-c default_transaction_read_only=on")

def failure_category(stderr):
    # Return fixed diagnostic categories only. Never interpolate raw stderr, host or credentials.
    msg = stderr.decode("utf-8", errors="replace").lower()
    groups = (
        ("AUTHENTICATION_FAILED", ("password authentication failed", "authentication failed", "no password supplied", "sasl authentication")),
        ("POOLER_TENANT_OR_USER", ("tenant or user not found", "tenant not found", "user not found")),
        ("TLS_CERTIFICATE", ("certificate verify failed", "certificate verification failed", "root certificate", "certificate does not match", "certificate has expired", "unable to get local issuer", "self-signed certificate", "ssl certificate")),
        ("TLS_NEGOTIATION", ("ssl error", "ssl connection", "tls", "does not support ssl", "ssl required")),
        ("DNS_FAILURE", ("could not translate host name", "name or service not known", "temporary failure in name resolution")),
        ("NETWORK_UNREACHABLE", ("network is unreachable", "no route to host", "connection refused", "connection timed out", "timeout expired")),
        ("DATABASE_PERMISSION", ("permission denied", "must be owner", "insufficient privilege")),
        ("SQL_COMPOSITE_TYPE", ("does not have a composite type",)),
        ("DATABASE_NOT_FOUND", ("database", "does not exist")),
        ("SERVER_DISCONNECTED", ("server closed the connection", "connection reset by peer")),
        ("CONTAINER_ERROR", ("no such container", "error response from daemon", "docker:")),
    )
    for category, markers in groups:
        if category == "DATABASE_NOT_FOUND":
            if all(marker in msg for marker in markers):
                return category
        elif any(marker in msg for marker in markers):
            return category
    return "UNCLASSIFIED"

def run(container, args, *, remote=None, data=None, output=None, label):
    env = os.environ.copy()
    env.pop("TYCOON_II_DATABASE_URL", None)
    env.pop("TYCOON_II_DATABASE_PASSWORD", None)
    env.pop("TYCOON_II_SSL_ROOT_CERT", None)
    env.pop("TYCOON_II_RCLONE_CONF", None)
    cmd = ["docker","exec","-i"]
    if remote:
        env.update(remote)
        for name in remote:
            cmd += ["-e",name]
    cmd += [container,*args]
    proc = subprocess.run(cmd, input=data, stdout=output if output is not None else subprocess.PIPE,
                          stderr=subprocess.PIPE, env=env, timeout=120)
    # Never log raw connection diagnostics or archive contents.
    if proc.returncode:
        raise RuntimeError(f"{label} failed (exit {proc.returncode}); category={failure_category(proc.stderr)}")
    return proc.stdout

# Canonicalize session-dependent JSON and catalog deparsing on both databases.
CANONICAL_SESSION = """
SET search_path = pg_catalog;
SET TIME ZONE 'UTC';
SET DateStyle = 'ISO, YMD';
SET IntervalStyle = 'postgres';
SET bytea_output = 'hex';
SET extra_float_digits = 3;
"""
def psql(container, sql, remote=None, database="postgres"):
    args = ["psql","-X","-qAt","-v","ON_ERROR_STOP=1"]
    if remote is None:
        args += ["-U","postgres","-d",database]
    return run(container,args,remote=remote,data=CANONICAL_SESSION.encode()+(sql.encode() if isinstance(sql,str) else sql),label="verification SQL")

def check_identity(state):
    if (state.get("id") != INSTALLATION or state.get("lifecycle") not in ("design","active","paused") or
        state.get("server_major") != 17 or state.get("pending") != 0 or
        state.get("core_version") != "0.1.0-dev" or state.get("interface_version") != 1 or
        state.get("canon_version") != CANON or state.get("config_digest") != CONFIG or
        state.get("actual_config_digest") != CONFIG or state.get("installations") != 1):
        raise RuntimeError("Unexpected bound installation identity, version, lifecycle, config or pending state")
    if state["lifecycle"] == "design" and any(state[k] != 0 for k in ("revision","tick","epoch","entities","operations","draws")):
        raise RuntimeError("Design installation is not at zero state")

def check_acl(data):
    if data["tables_without_rls"] or data["definers"] or len(data["roles"]) != 3:
        raise RuntimeError("Unexpected access-control structure")
    if any(r["usage"] or r["table_grants"] or r["routine_grants"] for r in data["roles"]):
        raise RuntimeError("Unexpected API role access")

def install_root_certificate(container, pem):
    pem = pem.strip()
    if not pem.startswith("-----BEGIN CERTIFICATE-----") or not pem.endswith("-----END CERTIFICATE-----") or "PRIVATE KEY" in pem:
        raise RuntimeError("Set TYCOON_II_SSL_ROOT_CERT to the Supabase CA certificate in PEM format")
    try:
        ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT).load_verify_locations(cadata=pem)
    except (ValueError, ssl.SSLError):
        raise RuntimeError("Supabase CA certificate is not valid PEM") from None
    # Fixed local path in the disposable service container. Never print certificate or credentials.
    path = "/tmp/tycoon-ii-root.crt"
    run(container, ["sh", "-c", "umask 077; cat > /tmp/tycoon-ii-root.crt"],
        data=(pem + "\n").encode(), label="local CA installation")
    return path


def sha(data):
    return hashlib.sha256(data).hexdigest()

def verify_fingerprint(expected, actual):
    # Only object names are reported on mismatch, never raw rows, secrets or seeds.
    def unpack(value):
        result = {}
        for line in value.decode("utf-8").splitlines():
            key, sep, digest = line.partition("|")
            if not sep or not key or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest) or key in result:
                raise RuntimeError("Malformed database fingerprint output")
            result[key] = digest
        if not result:
            raise RuntimeError("Empty database fingerprint output")
        return result
    left,right = unpack(expected),unpack(actual)
    mismatches = sorted(k for k in left.keys() | right.keys() if left.get(k) != right.get(k))
    if mismatches:
        raise RuntimeError("Restored fingerprint mismatch: " + ", ".join(mismatches))
    if expected != actual:
        raise RuntimeError("Canonical fingerprint row ordering differs")
    print("PASS all " + str(len(left)) + " restored fingerprints match",flush=True)

def main():
    if os.environ.get("GITHUB_REPOSITORY") != "Greedix-code/tycoon-game-II" or os.environ.get("GITHUB_EVENT_NAME") != "workflow_dispatch" or os.environ.get("GITHUB_REF") != "refs/heads/main":
        raise RuntimeError("Private manual main workflow required")
    binding = json.loads((ROOT/"infrastructure/binding.json").read_text())
    if (binding["database_project_id"],binding["installation_id"],binding["canon_ref"],binding["config_digest"],binding["backup_destination"]) != (PROJECT,INSTALLATION,CANON,CONFIG,"gdrive:"+FOLDER):
        raise RuntimeError("Backup target conflicts with binding")
    container = os.environ["PG_CONTAINER"]
    raw_password = os.environ.get("TYCOON_II_DATABASE_PASSWORD")
    remote = connection(os.environ.get("TYCOON_II_DATABASE_URL",""), raw_password)
    print("Database password source: " + ("separate raw password secret" if raw_password else "URL-decoded password"), flush=True)
    del raw_password
    remote["PGSSLROOTCERT"] = install_root_certificate(container,os.environ.get("TYCOON_II_SSL_ROOT_CERT",""))
    config = os.environ.get("TYCOON_II_RCLONE_CONF","")
    if not config.strip():
        raise RuntimeError("TYCOON_II_RCLONE_CONF missing")
    if "[gdrive]" not in config:
        try: config = base64.b64decode(config,validate=True).decode()
        except Exception: raise RuntimeError("Invalid rclone config") from None
    parsed=configparser.ConfigParser(interpolation=None)
    try: parsed.read_string(config)
    except Exception: raise RuntimeError("Invalid rclone config") from None
    if not parsed.has_section("gdrive") or parsed["gdrive"].get("type")!="drive" or parsed["gdrive"].get("team_drive"):
        raise RuntimeError("Private My Drive gdrive remote required")
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as temp:
        root=pathlib.Path(temp)
        rcfile=root/"rclone.conf";rcfile.write_text(config)
        del config,parsed
        def rc(*args):
            env=os.environ.copy()
            for k in ("TYCOON_II_DATABASE_URL","TYCOON_II_DATABASE_PASSWORD","TYCOON_II_SSL_ROOT_CERT","TYCOON_II_RCLONE_CONF"): env.pop(k,None)
            p=subprocess.run(["rclone","--config",str(rcfile),"--drive-root-folder-id",FOLDER,*args],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=180)
            if p.returncode: raise RuntimeError("Drive operation failed: "+args[0])
            return p.stdout
        # Empty folder is verified private by owner-side connector before first run.
        # Existing conflicting binding or nonempty unbound folder is never overwritten.
        marker={"format_version":1,"installation_id":INSTALLATION}
        entries=rc("lsf","gdrive:","--max-depth","1").decode().splitlines()
        if "backup-binding.json" not in entries:
            if entries: raise RuntimeError("Nonempty unbound backup destination")
            local=root/"backup-binding.json";local.write_text(json.dumps(marker)+"\n")
            rc("copyto",str(local),"gdrive:backup-binding.json","--immutable")
        if json.loads(rc("cat","gdrive:backup-binding.json"))!=marker:
            raise RuntimeError("Backup namespace identity mismatch")
        before=json.loads(psql(container,IDENTITY,remote));check_identity(before)
        acl=json.loads(psql(container,ACL,remote));check_acl(acl)
        print("PASS native TLS identity, namespace and private source ACL",flush=True)
        fingerprint=psql(container,FINGERPRINT,remote)
        print("PASS source table, sequence and schema fingerprints",flush=True)
        archive=root/"capture.dump"
        with archive.open("xb") as out:
            run(container,["pg_dump","-Fc","-n","rpg","-n","rpg_ledger","-n","tycoon"],remote=remote,output=out,label="read-only native archive")
        if json.loads(psql(container,IDENTITY,remote))!=before or psql(container,FINGERPRINT,remote)!=fingerprint or json.loads(psql(container,ACL,remote))!=acl:
            raise RuntimeError("Source changed during capture; no checkpoint claim")
        checkpoint=str(uuid.uuid4())
        evidence={"format_version":1,"installation_id":INSTALLATION,"checkpoint_id":checkpoint,"source_project":PROJECT,
          "revision":before["revision"],"tick":before["tick"],"epoch":before["epoch"],"lifecycle":before["lifecycle"],
          "config_digest":CONFIG,"canon_version":CANON,"core_version":before["core_version"],"engine_source_commit":binding["core_source_commit"],
          "archive_sha256":sha(archive.read_bytes()),"archive_bytes":archive.stat().st_size,"fingerprint_sha256":sha(fingerprint),
          "capture_utc":datetime.now(timezone.utc).isoformat(),"verification_source_commit":os.environ["GITHUB_SHA"],
          "verification_run_id":os.environ["GITHUB_RUN_ID"]}
        print("PASS archive capture and unchanged source",flush=True)
        name=checkpoint+".zip";bundle=root/name
        with zipfile.ZipFile(bundle,"x",compression=zipfile.ZIP_STORED) as z:
            z.write(archive,"archive.dump");z.writestr("receipt.json",json.dumps(evidence,sort_keys=True))
        rc("copyto",str(bundle),"gdrive:"+name,"--immutable")
        retrieved=root/"retrieved.zip";rc("copyto","gdrive:"+name,str(retrieved),"--immutable")
        print("PASS private archive retained and retrieved",flush=True)
        if sha(retrieved.read_bytes())!=sha(bundle.read_bytes()):
            raise RuntimeError("Retrieved Drive bundle hash mismatch")
        with zipfile.ZipFile(retrieved) as z:
            if sorted(z.namelist())!=["archive.dump","receipt.json"] or json.loads(z.read("receipt.json"))!=evidence:
                raise RuntimeError("Retained bundle receipt mismatch")
            restored_bytes=z.read("archive.dump")
        if len(restored_bytes)!=evidence["archive_bytes"] or sha(restored_bytes)!=evidence["archive_sha256"]:
            raise RuntimeError("Retained archive hash mismatch")
        # Restore only inside disposable local service, never a remote project.
        psql(container,"CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN;")
        run(container,["createdb","-U","postgres","backup_restored"],label="isolated restore target")
        run(container,["pg_restore","-U","postgres","--exit-on-error","--single-transaction","-d","backup_restored"],data=restored_bytes,label="restore exact retrieved archive")
        restored=json.loads(psql(container,IDENTITY,database="backup_restored"))
        restored_acl=json.loads(psql(container,ACL,database="backup_restored"));check_acl(restored_acl)
        if restored!=before:
            keys=sorted(k for k in before.keys() | restored.keys() if before.get(k)!=restored.get(k))
            raise RuntimeError("Restored installation identity mismatch: "+", ".join(keys))
        if restored_acl!=acl:
            raise RuntimeError("Restored ACL metadata mismatch")
        print("PASS restored installation identity and private ACL",flush=True)
        verify_fingerprint(fingerprint,psql(container,FINGERPRINT,database="backup_restored"))
        evidence.update({"acl_match":True,"restore_verified":True,"retained_retrieved":True,"folder_id":FOLDER,
          "file_name":name,"bundle_sha256":sha(retrieved.read_bytes()),"bundle_bytes":retrieved.stat().st_size})
        evidence_path=root/(checkpoint+".verified.json");evidence_path.write_text(json.dumps(evidence,sort_keys=True)+"\n")
        rc("copyto",str(evidence_path),"gdrive:"+evidence_path.name,"--immutable")
        if json.loads(rc("cat","gdrive:"+evidence_path.name))!=evidence:
            raise RuntimeError("Retained verification evidence readback differs")
        print("TYCOON_II_DRIVE_RESTORE_VERIFIED "+json.dumps(evidence,sort_keys=True),flush=True)

if __name__=="__main__":
    main()
