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
# Test-only profile derived from the approved static manifest; no production installation is used.
test_manifest="$(python3 -c 'import json; m=json.load(open("game/candidate/manifest.json")); m["modules"]["tycoon"]["config"]["mode"]="candidate-testing-only"; m["context_profile"]["mode"]="candidate-testing-only"; print(json.dumps(m))')"
"${psql[@]}" -1 -v "manifest=$test_manifest" -f game/candidate/finance-smoke.sql -f game/candidate/system-smoke.sql -f game/candidate/period-smoke.sql -f game/candidate/progression-smoke.sql -f game/candidate/reward-smoke.sql -f game/candidate/read-smoke.sql -f game/candidate/cultivation-smoke.sql -f game/candidate/mission-smoke.sql -f game/candidate/achievement-smoke.sql -f game/candidate/world-smoke.sql -f game/candidate/economic-smoke.sql -f game/candidate/title-smoke.sql -f game/candidate/equity-smoke.sql -f game/candidate/portfolio-smoke.sql -f game/candidate/event-smoke.sql -f game/candidate/capability-smoke.sql -f game/candidate/inventory-smoke.sql -f game/candidate/comprehension-smoke.sql -f game/candidate/frontier-smoke.sql -f game/candidate/condition-smoke.sql -f game/candidate/risk-smoke.sql -f game/candidate/subsidiary-smoke.sql -f game/candidate/independent-smoke.sql -f game/candidate/distribution-smoke.sql -f game/candidate/barter-smoke.sql >/dev/null
"${psql[@]}" <<'SQL' >/dev/null
DO $$
DECLARE i rpg.installation%ROWTYPE; o rpg.operations%ROWTYPE;
BEGIN
 SELECT * INTO STRICT i FROM rpg.installation;
 SELECT * INTO STRICT o FROM rpg.operations WHERE committed_revision=i.revision;
 PERFORM rpg.require(rpg.verify(i.id,o.id,o.request_hash)->>'status'='verified','fresh connection verify');
 RAISE NOTICE 'fresh candidate receipt verified after commit';
END $$;
SQL

# Concurrent exact retry of the same candidate request in two independent sessions.
# Only synthetic fixture data and a local socket are used. Store request/receipts in temporary files.
"${psql[@]}" -At <<'SQL' >"$tmp/retry.json"
SELECT jsonb_build_object('installation_id',i.id,'interface_version',1,'core_version',i.core_version,'request_id',gen_random_uuid(),'expected_revision',i.revision::text,'context_epoch',i.context_epoch::text,'config_digest',i.config_digest,'authorization',jsonb_build_object('reference','synthetic concurrent retry','max_tick',i.tick::text,'scopes',jsonb_build_array('tycoon.draw'),'mandates','[]'::jsonb),'target_tick',i.tick::text,'effects',jsonb_build_array(jsonb_build_object('action','tycoon.draw','tick',i.tick::text,'args',jsonb_build_object('credit_id',(SELECT e.id FROM tycoon.entitlement e WHERE NOT EXISTS(SELECT 1 FROM tycoon.reward_grant g WHERE g.credit_id=e.id) ORDER BY e.tick,e.id LIMIT 1))))) FROM rpg.installation i;
SQL
retry="$(cat "$tmp/retry.json")"
"${psql[@]}" -At -v "req=$retry" >"$tmp/retry-a" <<'SQL' &
SELECT rpg.digest(rpg.commit(:'req'::jsonb));
SQL
pid_a=$!
"${psql[@]}" -At -v "req=$retry" >"$tmp/retry-b" <<'SQL' &
SELECT rpg.digest(rpg.commit(:'req'::jsonb));
SQL
pid_b=$!
wait "$pid_a"
wait "$pid_b"
cmp -s "$tmp/retry-a" "$tmp/retry-b"
"${psql[@]}" -At -v "req=$retry" <<'SQL' >/dev/null
SELECT rpg.require(rpg.verify((p->>'installation_id')::uuid,(p->>'request_id')::uuid,rpg.digest(p))->>'status'='verified' AND (SELECT count(*) FROM tycoon.reward_grant WHERE operation_id=(p->>'request_id')::uuid)=1 AND (SELECT count(*) FROM rpg.draws WHERE operation_id=(p->>'request_id')::uuid)=3,'concurrent exact retry verification') FROM (SELECT :'req'::jsonb AS p) q;
SQL
echo "Concurrent exact retry: one grant, one draw triplet, identical verified receipt."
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

echo "Candidate finance, System, month-close, progression, reward and recovery suite passed."
