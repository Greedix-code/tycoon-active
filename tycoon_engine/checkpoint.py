"""Administrative checkpoint and non-destructive restore rehearsal.

Only trusted private archives. No production restore, deletion, role creation
or adoption. PostgreSQL client binaries must be installed separately.
The owner keeps the exported snapshot alive for the entire dump.
"""
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess

import psycopg
from psycopg import sql
from psycopg.conninfo import conninfo_to_dict
from psycopg.rows import dict_row

from .persistence import StateError,canonical


def checksum(path):
    h=sha256()
    with Path(path).open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""):
            h.update(chunk)
    return h.hexdigest()


def client_env(dsn):
    # Do not put passwords or connection strings into process arguments/logs.
    mapping={"host":"PGHOST","hostaddr":"PGHOSTADDR","port":"PGPORT",
             "dbname":"PGDATABASE","user":"PGUSER","password":"PGPASSWORD",
             "sslmode":"PGSSLMODE","sslrootcert":"PGSSLROOTCERT",
             "sslcert":"PGSSLCERT","sslkey":"PGSSLKEY","connect_timeout":"PGCONNECT_TIMEOUT"}
    terms=conninfo_to_dict(dsn)
    if not terms.get("dbname") or not terms.get("user") or set(terms)-set(mapping):
        raise StateError("explicit supported administrative connection required")
    env={k:v for k,v in os.environ.items() if not k.startswith("PG")}
    env.update({mapping[k]:str(v) for k,v in terms.items()})
    return env


def run_client(program,args,dsn):
    try:
        subprocess.run([program,*args],env=client_env(dsn),check=True,
                       stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=180)
    except (OSError,subprocess.SubprocessError) as exc:
        raise StateError(program+" failed; inspect administrative configuration privately") from None


def admin(conn):
    row=conn.execute("""SELECT current_database() AS database,
        current_user AS role, EXISTS(SELECT 1 FROM pg_roles
        WHERE rolname=current_user AND rolsuper) AS superuser,
        EXISTS(SELECT 1 FROM pg_database WHERE datname=current_database()
        AND datdba=(SELECT oid FROM pg_roles WHERE rolname=current_user)) AS owner""").fetchone()
    if not row["superuser"] and not row["owner"]:
        raise StateError("administrative database owner required")
    return row


def snapshot(conn):
    """Exact all-table content fingerprint, only for checkpoint administration."""
    campaign=conn.execute("SELECT * FROM tycoon.campaign").fetchone()
    if not campaign:
        raise StateError("missing campaign binding")
    if campaign["verification_required"] is not None:
        raise StateError("checkpoint requires verified campaign")
    binding={k:str(campaign[k]) if k=="campaign_id" else campaign[k] for k in
        ("campaign_id","module_id","module_version","module_digest","engine_version",
         "schema_version","generation","revision","tick")}
    tables=conn.execute("""SELECT tablename FROM pg_catalog.pg_tables
        WHERE schemaname='tycoon' ORDER BY tablename""").fetchall()
    fingerprints={}
    for table in tables:
        name=table["tablename"]
        h=sha256()
        count=0
        query=sql.SQL('SELECT to_jsonb(t)::text AS body FROM tycoon.{} t ORDER BY (to_jsonb(t)::text) COLLATE "C"').format(sql.Identifier(name))
        with conn.cursor(name="checkpoint_rows") as cur:
            cur.execute(query)
            for row in cur:
                data=row["body"].encode("utf-8")
                h.update(len(data).to_bytes(8,"big"))
                h.update(data)
                count+=1
        fingerprints[name]={"rows":count,"sha256":h.hexdigest()}
    return {"binding":binding,"tables":fingerprints}


def capture(owner_dsn,directory,*,expected_campaign,source_commit):
    """Publish a manifest last; an incomplete directory is not a checkpoint."""
    if not isinstance(source_commit,str) or len(source_commit)!=40 or any(c not in "0123456789abcdef" for c in source_commit):
        raise StateError("pinned source commit required")
    path=Path(directory)
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        source=admin(conn)
        state=snapshot(conn)
        if state["binding"]["campaign_id"]!=str(expected_campaign):
            raise StateError("checkpoint campaign mismatch")
        path.mkdir(mode=0o700,parents=False,exist_ok=False)
        archive=path/"campaign.dump"
        snap=conn.execute("SELECT pg_export_snapshot() AS id").fetchone()["id"]
        run_client("pg_dump",["--format=custom","--schema=tycoon","--snapshot="+snap,
                             "--file="+str(archive)],owner_dsn)
        archive.chmod(0o600)
        manifest={"format":1,"source_database":source["database"],"source_commit":source_commit,
                  "archive_sha256":checksum(archive),**state}
        pending=path/"manifest.tmp"
        pending.write_text(canonical(manifest)+"\n",encoding="utf-8")
        pending.chmod(0o600)
        pending.replace(path/"manifest.json")
    return manifest


def restore_rehearsal(owner_dsn,directory,*,expected_campaign,expected_source_commit):
    """Restore only into an explicitly named empty disposable database.

    Database/role creation, independent backup retention and production
    adoption are separate administrative tasks. Preserve schema ACLs;
    role identities must already exist on the rehearsal cluster.
    """
    path=Path(directory)
    try:
        manifest=json.loads((path/"manifest.json").read_text(encoding="utf-8"))
        archive=path/"campaign.dump"
        valid=(manifest["format"]==1 and manifest["binding"]["campaign_id"]==str(expected_campaign)
               and manifest["source_commit"]==expected_source_commit
               and manifest["archive_sha256"]==checksum(archive))
    except (OSError,ValueError,KeyError,TypeError):
        valid=False
    if not valid:
        raise StateError("checkpoint manifest or archive mismatch")
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        target=admin(conn)
        name=target["database"]
        if not name.startswith("tycoon_restore_") or name==manifest["source_database"]:
            raise StateError("restore requires separate disposable database")
        existing=conn.execute("""SELECT 1 FROM pg_namespace WHERE nspname NOT LIKE 'pg_%'
            AND nspname NOT IN ('information_schema','public') LIMIT 1""").fetchone()
        objects=conn.execute("""SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
            WHERE n.nspname='public' LIMIT 1""").fetchone()
        if existing or objects:
            raise StateError("restore destination is not empty")
    run_client("pg_restore",["--dbname="+name,"--single-transaction","--exit-on-error","--no-owner",str(archive)],owner_dsn)
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        restored=snapshot(conn)
        if restored!={k:manifest[k] for k in ("binding","tables")}:
            raise StateError("restored state fingerprint mismatch")
    return {"status":"verified_rehearsal","binding":restored["binding"],
            "table_count":len(restored["tables"]),"archive_sha256":manifest["archive_sha256"]}
