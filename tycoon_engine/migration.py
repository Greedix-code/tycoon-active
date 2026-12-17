"""Administrative rehearsals; never adopt or upgrade a live campaign here."""
from pathlib import Path
import re
import psycopg
from psycopg.rows import dict_row
from . import ENGINE_VERSION
from .checkpoint import admin,snapshot
from .persistence import StateError

SCHEMA_VERSION=2


def require_disposable(conn):
    name=admin(conn)["database"]
    if not re.fullmatch(r"tycoon_(?:ci|restore)_[0-9a-f]{32}",name):
        raise StateError("migration requires disposable database")


def locked_binding(conn,expected):
    row=conn.execute("SELECT * FROM tycoon.campaign FOR UPDATE").fetchone()
    if not row or any(str(row[k])!=str(expected[k]) for k in
        ("campaign_id","module_id","module_version","module_digest","engine_version",
         "schema_version","generation","revision","tick")):
        raise StateError("migration binding mismatch")
    if row["verification_required"] is not None:
        raise StateError("migration requires verified state")
    if row["engine_version"]!=ENGINE_VERSION:
        raise StateError("unsupported engine version")
    return row


def migrate_v1_rehearsal(owner_dsn,*,checkpoint_manifest):
    """Upgrade a verified copy of the preceding schema; no rule changes.

    Manifest originates from private checkpoint capture. All preexisting
    table fingerprints other than the campaign binding must be preserved.
    A restored archive must already have been independently verified.
    """
    expected=checkpoint_manifest["binding"]
    if expected["schema_version"]!=1 or expected["generation"]!=1:
        raise StateError("unsupported migration starting version")
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        require_disposable(conn)
        locked_binding(conn,expected)
        before=snapshot(conn)
        if before!={k:checkpoint_manifest[k] for k in ("binding","tables")}:
            raise StateError("migration checkpoint state mismatch")
        migration=Path(__file__).resolve().parents[1]/"sql"/"010_generation.sql"
        conn.execute(migration.read_text(encoding="utf-8"))
        after=snapshot(conn)
        expected_binding={**before["binding"],"schema_version":2}
        if (after["binding"]!=expected_binding or
            set(after["tables"])!=set(before["tables"])|{"generation_transition"} or
            any(after["tables"][k]!=v for k,v in before["tables"].items() if k!="campaign")):
            raise StateError("migration preservation verification failed")
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        if snapshot(conn)!=after:
            raise StateError("migration independent readback failed")
    return {"status":"verified_migration_rehearsal","binding":after["binding"]}


def invalidate_generation_rehearsal(owner_dsn,*,checkpoint_manifest,reason,minimum_generation):
    """Rehearse a restore cutover. Never change or overwrite a live database.

    The operator supplies the highest generation of the superseded live
    installation; the replacement must exceed it, even for an older backup.
    Preserve fictional time, revision, pending decisions and RNG history.
    """
    expected=checkpoint_manifest["binding"]
    archive=checkpoint_manifest["archive_sha256"]
    if (expected["schema_version"]!=SCHEMA_VERSION or
        type(minimum_generation) is not int or minimum_generation<1 or
        not isinstance(reason,str) or not reason.strip() or len(reason)>500 or
        not isinstance(archive,str) or not re.fullmatch(r"[a-f0-9]{64}",archive)):
        raise StateError("invalid generation rehearsal terms")
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        require_disposable(conn)
        row=locked_binding(conn,expected)
        before=snapshot(conn)
        if before!={k:checkpoint_manifest[k] for k in ("binding","tables")}:
            raise StateError("generation checkpoint state mismatch")
        generation=max(row["generation"],minimum_generation)+1
        if generation>2**63-1:
            raise StateError("generation exhausted")
        conn.execute("""UPDATE tycoon.campaign SET generation=%s,
            generation_start_revision=revision,generation_start_tick=tick WHERE singleton""",(generation,))
        conn.execute("INSERT INTO tycoon.generation_transition VALUES (%s,%s,%s,%s,%s,%s)",
            (generation,row["generation"],row["revision"],row["tick"],reason,archive))
        after=snapshot(conn)
        if (after["binding"]!={**before["binding"],"generation":generation} or
            any(after["tables"][k]!=v for k,v in before["tables"].items()
                if k not in ("campaign","generation_transition"))):
            raise StateError("generation preservation verification failed")
    with psycopg.connect(owner_dsn,row_factory=dict_row) as conn:
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        if snapshot(conn)!=after:
            raise StateError("generation independent readback failed")
    return {"status":"verified_generation_rehearsal","binding":after["binding"]}
