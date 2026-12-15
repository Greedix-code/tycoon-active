#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
engine="$(realpath "$1")"
python3 - "$engine" <<'PY'
import hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1])
for path,want in json.load(open("game/runtime/engine-source-lock.json"))["blobs"].items():
    data=(root/path).read_bytes()
    got=hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()
    if got != want: raise SystemExit("pinned source mismatch: "+path)
print("Pinned upstream source blobs verified")
PY
: "${PGBIN:?Set PGBIN to PostgreSQL 16 or 17 bin directory}"
case "$("$PGBIN/postgres" --version)" in *" 16."*|*" 17."*) ;; *) exit 1;; esac
test "$(id -u)" -ne 0
tmp="$(mktemp -d)"
cleanup(){ "$PGBIN/pg_ctl" -D "$tmp/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$tmp"; }
trap cleanup EXIT
unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGUSER PGPASSWORD PGSERVICE PGSERVICEFILE PGOPTIONS PGSSLMODE PGCONNECT_TIMEOUT PGAPPNAME
"$PGBIN/initdb" -D "$tmp/data" -A trust --no-locale -E UTF8 >/dev/null
"$PGBIN/pg_ctl" -D "$tmp/data" -l "$tmp/server.log" -o "-h '' -k '$tmp' -p 55432" -w start >/dev/null
psql=("$PGBIN/psql" -X -q -v ON_ERROR_STOP=1 -h "$tmp" -p 55432 -U "$(id -un)" -d postgres)
"${psql[@]}" -1 -f "$engine/core/001_schema.sql" -f "$engine/core/002_helpers.sql" -f "$engine/core/003_turn.sql" -f "$engine/core/004_read.sql" -f "$engine/modules/ledger/install.sql" -f game/candidate/install.sql -v "catalog=$(cat gm/system/reward-pool-v1.json)" -f game/candidate/install-system.sql -f game/candidate/install-period.sql -f game/candidate/install-progression.sql -v "adapters=$(cat gm/system/effect-adapters-v1.json)" -f game/candidate/install-reward.sql -f game/candidate/install-cultivation.sql -f game/candidate/install-mission.sql -f game/candidate/install-achievement.sql -f game/candidate/install-read.sql -f game/candidate/install-world.sql -f game/candidate/install-economic.sql -f game/candidate/install-equity.sql -f game/candidate/install-title.sql -f game/candidate/install-portfolio.sql -f game/candidate/install-events.sql -f game/candidate/install-genesis.sql -f game/candidate/install-capability.sql -f game/candidate/install-inventory.sql -f game/candidate/install-comprehension.sql -f game/candidate/install-frontier.sql -f game/candidate/install-conflict.sql -f game/candidate/install-condition.sql -f game/candidate/install-risk.sql -f game/candidate/install-distribution.sql -f game/candidate/install-barter.sql -v "generator=$(cat gm/system/reward-generator-v2.json)" -f game/candidate/v2/install-generator.sql -f game/candidate/v2/install-generated-delivery.sql >/dev/null
# V2 is deliberately a fresh testing-only manifest, never a production installation.
test_manifest="$(python3 -c 'import json; m=json.load(open("game/candidate/manifest.json")); m["modules"]["tycoon"]["config"]["mode"]="candidate-testing-only"; m["context_profile"]["mode"]="candidate-testing-only"; m["streams"] += ["tycoon.theme","tycoon.category","tycoon.reward_attribute"]; print(json.dumps(m))')"
"${psql[@]}" -1 -v "manifest=$test_manifest" -f game/candidate/v2/generator-smoke.sql -f game/candidate/v2/delivery-smoke.sql >/dev/null
"${psql[@]}" <<'SQL'
DO $$
DECLARE i rpg.installation%ROWTYPE; o rpg.operations%ROWTYPE; g rpg.operations%ROWTYPE;
BEGIN
 SELECT * INTO STRICT i FROM rpg.installation;
 SELECT * INTO STRICT o FROM rpg.operations WHERE committed_revision=i.revision;
 SELECT op.* INTO STRICT g FROM rpg.operations op JOIN tycoon.genesis_receipt gr ON gr.operation_id=op.id;
 PERFORM rpg.require(rpg.verify(i.id,o.id,o.request_hash)->>'status'='verified' AND rpg.verify(i.id,g.id,g.request_hash)->>'status'=CASE WHEN g.id=o.id THEN 'verified' ELSE 'historical_receipt' END,'fresh v2 receipt verification');
 RAISE NOTICE 'fresh v2 genesis and latest receipt independently verified';
END $$;
SQL
echo "V2 generator selection, attributes and actual sampled generated reward delivery passed."
