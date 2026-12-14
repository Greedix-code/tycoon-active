#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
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
"${psql[@]}" -1 -f "$engine/core/001_schema.sql" -f "$engine/core/002_helpers.sql" -f "$engine/core/003_turn.sql" -f "$engine/core/004_read.sql" -f "$engine/modules/ledger/install.sql" -f game/candidate/install.sql -v "catalog=$(cat gm/system/reward-pool-v1.json)" -f game/candidate/install-system.sql -f game/candidate/install-period.sql -f game/candidate/install-progression.sql -v "adapters=$(cat gm/system/effect-adapters-v1.json)" -f game/candidate/install-reward.sql -f game/candidate/install-cultivation.sql -f game/candidate/install-mission.sql -f game/candidate/install-achievement.sql -f game/candidate/install-read.sql -f game/candidate/install-world.sql -f game/candidate/install-economic.sql -f game/candidate/install-equity.sql -f game/candidate/install-title.sql -f game/candidate/install-portfolio.sql -f game/candidate/install-events.sql -f game/candidate/install-genesis.sql -f game/candidate/install-capability.sql -f game/candidate/install-inventory.sql -f game/candidate/install-comprehension.sql -f game/candidate/install-frontier.sql -f game/candidate/install-conflict.sql -f game/candidate/install-condition.sql -f game/candidate/install-risk.sql -f game/candidate/install-distribution.sql -f game/candidate/install-barter.sql >/dev/null
"${psql[@]}" -1 -v "manifest=$(cat game/candidate/manifest.json)" -f game/candidate/strict-opening-test.sql >/dev/null
# Actual dump/restore into a separate disposable database on the same local cluster.
# The backup contains synthetic private data and is never uploaded or printed.
"$PGBIN/pg_dump" -h "$tmp" -p 55432 -U "$(id -un)" -Fc -f "$tmp/candidate.dump" postgres
"$PGBIN/createdb" -h "$tmp" -p 55432 -U "$(id -un)" candidate_restore
"$PGBIN/pg_restore" -h "$tmp" -p 55432 -U "$(id -un)" --exit-on-error -d candidate_restore "$tmp/candidate.dump"
cat >"$tmp/check-restore.sql" <<'SQL'
DO $$
DECLARE i rpg.installation%ROWTYPE; o rpg.operations%ROWTYPE;
BEGIN
 SELECT * INTO STRICT i FROM rpg.installation;
 SELECT * INTO STRICT o FROM rpg.operations WHERE committed_revision=i.revision;
 PERFORM rpg.require(rpg.verify(i.id,o.id,o.request_hash)->>'status'='verified','restored receipt verify');
 PERFORM rpg.require((SELECT count(*) FROM tycoon.genesis_receipt)=1 AND (SELECT count(*) FROM tycoon.reward_grant)=9 AND (SELECT count(*) FROM rpg.draws)=27 AND (SELECT count(*) FROM tycoon.reward_delivery)=(SELECT sum(quantity) FROM tycoon.reward_grant) AND (tycoon.read_opening(i.id,i.revision,i.context_epoch,i.config_digest)->>'undelivered_awakening_draws')='0' AND i.tick=0,'strict opening restoration invariant');
 PERFORM rpg.require(NOT EXISTS(SELECT 1 FROM rpg.operations WHERE status='pending') AND NOT has_schema_privilege('candidate_untrusted','tycoon','USAGE') AND NOT has_table_privilege('candidate_untrusted','tycoon.reward_grant','SELECT'),'restored private access and pending invariant');
END $$;
CREATE TEMP TABLE restore_hashes(name text PRIMARY KEY,digest text NOT NULL);
DO $$
DECLARE r record; h text;
BEGIN
 FOR r IN SELECT schemaname,tablename FROM pg_tables WHERE schemaname IN ('rpg','rpg_ledger','tycoon') ORDER BY schemaname,tablename LOOP
  EXECUTE format('SELECT rpg.digest(coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x)::text),''[]'')) FROM %I.%I x',r.schemaname,r.tablename) INTO h;
  INSERT INTO restore_hashes VALUES(r.schemaname||'.'||r.tablename,h);
 END LOOP;
END $$;
SELECT rpg.digest(jsonb_object_agg(name,digest ORDER BY name)) FROM restore_hashes;
SQL
"${psql[@]}" -At -f "$tmp/check-restore.sql" >"$tmp/original-hash"
"$PGBIN/psql" -X -q -v ON_ERROR_STOP=1 -h "$tmp" -p 55432 -U "$(id -un)" -d candidate_restore -At -f "$tmp/check-restore.sql" >"$tmp/restored-hash"
cmp -s "$tmp/original-hash" "$tmp/restored-hash"
echo "Disposable dump/restore: all authoritative table digests and latest receipt verified."

echo "Strict opening, actual delivery, ordinary purchase and recovery passed."
