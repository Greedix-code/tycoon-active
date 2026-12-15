#!/usr/bin/env python3
"""Guarded one-time production cutover. Uses the already tested SQL and native backup."""
import hashlib, importlib.util, json, os, pathlib, subprocess
ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("private_backup", ROOT/"infrastructure/private-backup.py")
b = importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)

OLD = "3d667574-50c2-4d1e-af82-40e3921f7df8"
NEW = "c475be97-d438-421b-b09f-26c627cd07e3"
CANON = "c142a1b93ed3de9ffc36298c738766effc993825"
CONFIG = "51096d9a1329baadf81ae9a55d904fb3bf5036151a05708529e1b63adaa85988"
FOLDER = "1N6fm26P9l0b8gb74ls3Cx0HJ24ZDDzU_"
V1_FINGERPRINT = "6559883620073fc2ce05cc2707e04f99fd8bbf981a5105062cc500c4378d87f9"
TESTED = "c7933d37b03a0c17f353be85a2468d8f0181dd0f"
HISTORICAL = "b7ef454fa38de4e828af5c7608e535c193e56b10"
SOURCE = ROOT/"validated-v2"
ENGINE = ROOT/"historical-validation/game/validation/pinned-engine"

def read(path):
    return path.read_text(encoding="utf-8")

def sha_commit(root):
    return subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"],text=True).strip()

def install_sql():
    # Derive the actual ordered install files from the successfully tested runner.
    # Only its install command is interpreted, never its synthetic fixtures.
    import shlex
    line, = [s for s in read(SOURCE/"game/candidate/v2/run-targeted.sh").splitlines()
              if s.startswith('"$\u007bpsql[@]\u007d" -1 -f "$engine/core/001_schema.sql"')]
    tokens = shlex.split(line)
    paths, variables = [], {}
    idx = 2
    while idx < len(tokens):
        t = tokens[idx]
        if t == ">/dev/null":
            break
        if t == "-f":
            p = tokens[idx+1]
            paths.append(ENGINE/p.removeprefix("$engine/") if p.startswith("$engine/") else SOURCE/p)
        elif t == "-v":
            k, value = tokens[idx+1].split("=",1)
            if not value.startswith("$(cat ") or not value.endswith(")"):
                raise RuntimeError("Unexpected tested install variable")
            variables[k] = read(SOURCE/value[6:-1])
        else:
            raise RuntimeError("Unexpected tested install command")
        idx += 2
    if len(paths) < 30 or set(variables) != {"catalog","adapters","generator"}:
        raise RuntimeError("Incomplete tested installation bundle")
    variables["manifest"] = read(SOURCE/"game/candidate/v2/manifest-proposal.json")
    return paths, variables

GUARD = """
LOCK TABLE rpg.installation IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
 IF (SELECT count(*) FROM rpg.installation)<>1 OR NOT EXISTS(
  SELECT 1 FROM rpg.installation WHERE id='3d667574-50c2-4d1e-af82-40e3921f7df8'
   AND lifecycle='active' AND revision=15 AND tick=980 AND context_epoch=1
   AND canon_version='a67df7166622dd4443932eb642dddd3f90ba5903'
   AND config_digest='773c4588485be397d66f40a89e36a59dcf7874bcaf0b2ac2c8314ae11234c95b'
   AND rpg.digest(config)=config_digest)
   OR EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending')
 THEN RAISE EXCEPTION 'V1 identity changed; refusing cutover'; END IF;
 IF EXISTS(SELECT 1 FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace
            WHERE n.nspname IN ('rpg','rpg_ledger','tycoon'))
 THEN RAISE EXCEPTION 'Unexpected extension in campaign schema'; END IF;
 IF EXISTS(
   SELECT 1 FROM pg_depend d
   CROSS JOIN LATERAL pg_identify_object(d.refclassid,d.refobjid,d.refobjsubid) src
   CROSS JOIN LATERAL pg_identify_object(d.classid,d.objid,d.objsubid) dep
   WHERE src.schema IN ('rpg','rpg_ledger','tycoon')
     AND dep.schema NOT IN ('rpg','rpg_ledger','tycoon','pg_toast')
     AND d.deptype='n')
 THEN RAISE EXCEPTION 'External schema dependency; refusing cascade'; END IF;
END
$guard$;
DROP SCHEMA tycoon, rpg_ledger, rpg CASCADE;
"""

FINISH = """
DO $privacy$
DECLARE t record;
BEGIN
 FOR t IN SELECT schemaname,tablename FROM pg_tables WHERE schemaname IN ('rpg','rpg_ledger','tycoon') LOOP
  EXECUTE format('ALTER TABLE %I.%I ENABLE ROW LEVEL SECURITY',t.schemaname,t.tablename);
 END LOOP;
END
$privacy$;
REVOKE ALL ON SCHEMA rpg,rpg_ledger,tycoon FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA rpg,rpg_ledger,tycoon FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA rpg,rpg_ledger,tycoon FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON ALL ROUTINES IN SCHEMA rpg,rpg_ledger,tycoon FROM PUBLIC,anon,authenticated,service_role;
SELECT rpg.initialize('c475be97-d438-421b-b09f-26c627cd07e3', :'manifest'::jsonb, 'Owner authorized V2 production deployment; design zero only');
DO $verify$
DECLARE i rpg.installation%ROWTYPE;
BEGIN
 SELECT * INTO STRICT i FROM rpg.installation;
 PERFORM rpg.require(i.id='c475be97-d438-421b-b09f-26c627cd07e3' AND i.lifecycle='design'
  AND i.revision=0 AND i.tick=0 AND i.context_epoch=0
  AND i.canon_version='c142a1b93ed3de9ffc36298c738766effc993825'
  AND i.config_digest='51096d9a1329baadf81ae9a55d904fb3bf5036151a05708529e1b63adaa85988'
  AND i.config_digest=rpg.digest(i.config)
  AND i.core_version='0.1.0-dev' AND i.interface_version=1
  AND EXISTS(SELECT 1 FROM rpg.modules WHERE name='tycoon' AND version='0.3.0-candidate')
  AND i.config#>>'{modules,tycoon,config,generator_digest}'=(SELECT rpg.digest(doc) FROM tycoon.generator_config)
  AND i.config#>>'{modules,tycoon,config,pool_digest}'=(SELECT rpg.digest(doc) FROM tycoon.catalog)
  AND i.config#>>'{modules,tycoon,config,adapter_digest}'=(SELECT rpg.digest(doc) FROM tycoon.adapter_catalog)
  AND NOT EXISTS(SELECT 1 FROM rpg.entities) AND NOT EXISTS(SELECT 1 FROM rpg.records)
  AND NOT EXISTS(SELECT 1 FROM rpg.events) AND NOT EXISTS(SELECT 1 FROM rpg.operations)
  AND NOT EXISTS(SELECT 1 FROM rpg.draws) AND NOT EXISTS(SELECT 1 FROM tycoon.entitlement)
  AND NOT EXISTS(SELECT 1 FROM tycoon.genesis_receipt)
  AND NOT EXISTS(SELECT 1 FROM rpg_ledger.accounts) AND NOT EXISTS(SELECT 1 FROM rpg_ledger.transfers)
  AND NOT EXISTS(SELECT 1 FROM rpg.streams WHERE name IN('tycoon.family','tycoon.entry')),
  'V2 exact design-zero installation');
END
$verify$;
"""

def main():
    if (os.environ.get("GITHUB_REPOSITORY"),os.environ.get("GITHUB_EVENT_NAME"),os.environ.get("GITHUB_REF")) != (
        "Greedix-code/tycoon-game-II","workflow_dispatch","refs/heads/main"):
        raise RuntimeError("Private manual main workflow required")
    if sha_commit(SOURCE)!=TESTED or sha_commit(ROOT/"historical-validation")!=HISTORICAL:
        raise RuntimeError("Pinned source checkout mismatch")
    for path, want in json.loads(read(SOURCE/"game/runtime/engine-source-lock.json"))["blobs"].items():
        data=(ENGINE/path).read_bytes()
        if hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()!=want:
            raise RuntimeError("Engine blob mismatch: "+path)
    binding_path=ROOT/"infrastructure/binding.json"
    old_binding=read(binding_path)
    binding=json.loads(old_binding)
    if (binding["database_project_id"],binding["installation_id"],binding["canon_ref"],binding["config_digest"],binding["backup_destination"]) != (
        b.PROJECT,OLD,b.CANON,b.CONFIG,"gdrive:"+b.FOLDER):
        raise RuntimeError("Authoritative V1 binding mismatch")
    container=os.environ["PG_CONTAINER"]
    remote=b.connection(os.environ.get("TYCOON_II_DATABASE_URL",""),os.environ.get("TYCOON_II_DATABASE_PASSWORD"))
    remote["PGSSLROOTCERT"]=b.install_root_certificate(container,os.environ.get("TYCOON_II_SSL_ROOT_CERT",""))
    before=json.loads(b.psql(container,b.IDENTITY,remote))
    if before["id"]==OLD:
        b.check_identity(before)
        b.check_acl(json.loads(b.psql(container,b.ACL,remote)))
        if (before["revision"],before["tick"],before["epoch"],before["lifecycle"])!=(15,980,1,"active"):
            raise RuntimeError("V1 final state mismatch")
        if b.sha(b.psql(container,b.FINGERPRINT,remote))!=V1_FINGERPRINT:
            raise RuntimeError("V1 final recovery fingerprint mismatch; no reset")
        paths, variables=install_sql()
        # One transaction: guard, drop only three campaign schemas, exact install,
        # initialize, assert design-zero and privacy before the transaction commits.
        acl=b.ACL.strip().rstrip(";")
        acl_guard="CREATE TEMP TABLE deploy_acl AS "+acl+";\n"
        acl_guard+="""
DO $acl$
DECLARE a jsonb;
BEGIN
 SELECT jsonb_build_object INTO STRICT a FROM deploy_acl;
 PERFORM rpg.require((a->>'tables_without_rls')::int=0 AND (a->>'definers')::int=0
  AND jsonb_array_length(a->'roles')=3
  AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(a->'roles') r
   WHERE (r->>'usage')::boolean OR (r->>'table_grants')::int<>0 OR (r->>'routine_grants')::int<>0),
 'private campaign ACL');
END
$acl$;
"""
        sql=GUARD+"\n"+"\n".join(read(p) for p in paths)+"\n"+FINISH+acl_guard
        if any(line.strip().upper() in ("COMMIT;","ROLLBACK;","BEGIN;") for p in paths for line in read(p).splitlines()):
            raise RuntimeError("Unexpected explicit transaction in installer")
        writable=dict(remote,PGOPTIONS="-c default_transaction_read_only=off")
        args=["psql","-X","-q","-1","-v","ON_ERROR_STOP=1"]
        for k,v in variables.items():
            args.extend(["-v",k+"="+v])
        args.extend(["-f","-"])
        b.run(container,args,remote=writable,data=sql.encode(),label="atomic V2 installation")
        print("PASS guarded atomic V2 cutover",flush=True)
    elif before["id"]==NEW:
        print("Existing V2 installation found; verify and capture only, no reset",flush=True)
    else:
        raise RuntimeError("Unexpected live installation; no reset")
    # Independent new connection; do not proceed if anything was activated.
    b.INSTALLATION,b.CANON,b.CONFIG,b.FOLDER=NEW,CANON,CONFIG,FOLDER
    state=json.loads(b.psql(container,b.IDENTITY,remote));b.check_identity(state)
    if state["lifecycle"]!="design":
        raise RuntimeError("V2 not at design zero")
    b.check_acl(json.loads(b.psql(container,b.ACL,remote)))
    print("TYCOON_II_V2_DESIGN_ZERO "+json.dumps(state,sort_keys=True),flush=True)
    # Local runner-only binding for the existing backup implementation.
    # The repository binding is not changed until independent evidence is reviewed.
    binding.update(installation_id=NEW,canon_ref=CANON,config_digest=CONFIG,
        backup_destination="gdrive:"+FOLDER,game_manifest_path="game/candidate/v2/manifest-proposal.json",pack_ref=TESTED)
    try:
        binding_path.write_text(json.dumps(binding)+"\n")
        b.main()
    finally:
        binding_path.write_text(old_binding)

if __name__=="__main__":
    main()
