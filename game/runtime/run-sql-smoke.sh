#!/usr/bin/env bash
# Source-level smoke test only; not installation or archive acceptance.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
engine="$(realpath "$1")"
python3 - "$engine" <<'PY'
import hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1])
lock=json.load(open("game/runtime/engine-source-lock.json"))
for path,want in lock["blobs"].items():
    data=(root/path).read_bytes()
    got=hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()
    if got != want: raise SystemExit("pinned source mismatch: "+path)
print("Pinned upstream source blobs verified")
PY
: "${PGBIN:?Set PGBIN to PostgreSQL 16 or 17 bin directory}"
case "$("$PGBIN/postgres" --version)" in *" 16."*|*" 17."*) ;; *) echo "Use PostgreSQL 16/17" >&2; exit 1;; esac
test "$(id -u)" -ne 0
tmp="$(mktemp -d)"
cleanup(){ "$PGBIN/pg_ctl" -D "$tmp/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$tmp"; }
trap cleanup EXIT
unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGSSLMODE PGCONNECT_TIMEOUT PGAPPNAME
"$PGBIN/initdb" -D "$tmp/data" -A trust --no-locale -E UTF8 >/dev/null
"$PGBIN/pg_ctl" -D "$tmp/data" -l "$tmp/server.log" -o "-h '' -k '$tmp' -p 55432" -w start >/dev/null
psql=("$PGBIN/psql" -X -q -v ON_ERROR_STOP=1 -h "$tmp" -p 55432 -U "$(id -un)" -d postgres)
"${psql[@]}" -1 -f "$engine/core/001_schema.sql" -f "$engine/core/002_helpers.sql" -f "$engine/core/003_turn.sql" -f "$engine/core/004_read.sql" -f "$engine/modules/ledger/install.sql" -v "catalog=$(cat gm/system/reward-pool-v1.json)" -f game/runtime/install-fixture.sql >/dev/null
"${psql[@]}" -1 -v "manifest=$(cat game/runtime/manifest.fixture.json)" -f game/runtime/smoke.sql -f game/runtime/portfolio-smoke.sql >/dev/null
# New connection after the fixture transaction committed; verify latest receipt against persisted state.
"${psql[@]}" <<'SQL' >/dev/null
DO $$
DECLARE i rpg.installation%ROWTYPE; o rpg.operations%ROWTYPE;
BEGIN
 SELECT * INTO STRICT i FROM rpg.installation;
 SELECT * INTO STRICT o FROM rpg.operations WHERE committed_revision=i.revision;
 PERFORM rpg.require(rpg.verify(i.id,o.id,o.request_hash)->>'status'='verified','post-commit reconnect verification');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending'),'unexpected pending state');
 RAISE NOTICE 'fresh connection post-commit verification passed';
END $$;
SQL
echo "Isolated source-level SQL smoke suite passed."
