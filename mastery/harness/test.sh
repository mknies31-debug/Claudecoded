#!/bin/bash
# Run: PGHOST=<dir> PGPORT=5544 PGUSER=pgtest ./test.sh
set -u; P="psql -d postgres -X -q -At -v ON_ERROR_STOP=1"
$P -c "drop schema public cascade; create schema public;" >/dev/null
$P -f "$(dirname "$0")/schema.sql" >/dev/null
pass=0; fail=0; ok(){ if [ "$2" = "$3" ]; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1 (got '$2' want '$3')"; fail=$((fail+1)); fi; }

# T1 idempotent enqueue
$P -c "select id from enqueue('k1','{\"a\":1}')" >/dev/null; $P -c "select id from enqueue('k1','{\"a\":1}')" >/dev/null
ok "T1a replay enqueue -> one row" "$($P -c "select count(*) from tasks where idem_key='k1'")" 1
$P -c "select enqueue('k1','{\"a\":2}')" >/dev/null 2>&1; rc=$?
ok "T1b key reuse w/ different intent rejected (psql -c exit 1)" "$rc" 1

# T2 concurrent claim: 300 tasks, 8 workers, no task claimed twice
$P -c "insert into tasks(idem_key,intent,intent_hash) select 'b'||g,'{}','x' from generate_series(1,300) g" >/dev/null
rm -f /tmp/claims.*; for w in 1 2 3 4 5 6 7 8; do
 ( while :; do id=$($P -c "select (claim('w$w')).id"); [ -z "$id" ] && break; echo $id >> /tmp/claims.$w; $P -c "select finish($id,'w$w',1,'done','{}')" >/dev/null; done ) &
done; wait
tot=$(cat /tmp/claims.* | wc -l); uniq=$(cat /tmp/claims.* | sort -u | wc -l)
ok "T2a every claimed id unique ($tot claims)" "$uniq" "$tot"
ok "T2b all 301 tasks claimed exactly once" "$tot" 301
ok "T2c all done" "$($P -c "select count(*) from tasks where state='done'")" 301

# T3 crash recovery + fencing
$P -c "select id from enqueue('crash','{}')" >/dev/null
id=$($P -c "select (claim('wA','1 second')).id"); sleep 2
ok "T3a lease expired -> janitor not yet dead (attempts<max)" "$($P -c "select janitor()")" 0
id2=$($P -c "select (claim('wB','60 seconds')).id")
ok "T3b other worker reclaims same task" "$id2" "$id"
ok "T3c stale worker heartbeat rejected" "$($P -c "select heartbeat($id,'wA',1)")" f
ok "T3d stale worker finish rejected" "$($P -c "select finish($id,'wA',1,'done','{\"stale\":true}')")" f
ok "T3e current worker finish accepted" "$($P -c "select finish($id,'wB',2,'done','{}')")" t

# T4 exhausted attempts -> dead, not lost
$P -c "select id from enqueue('poison','{}')" >/dev/null
for i in 1 2 3; do $P -c "select (claim('wX$i','1 second')).id" >/dev/null; sleep 1.2; done
$P -c "select janitor()" >/dev/null
ok "T4 poison task -> dead after max_attempts" "$($P -c "select state from tasks where idem_key='poison'")" dead

# T5 effect journal
tid=$($P -c "select id from tasks where idem_key='crash'")
ok "T5a first effect -> new" "$($P -c "select begin_effect('e1',$tid,'drive_write','h1')")" new
ok "T5b retry before confirm -> unknown (must verify)" "$($P -c "select begin_effect('e1',$tid,'drive_write','h1')")" unknown
$P -c "update effects set status='succeeded', response='{\"fileId\":\"x\"}' where idem_key='e1'" >/dev/null
ok "T5c retry after success -> replay" "$($P -c "select begin_effect('e1',$tid,'drive_write','h1')")" replay
$P -c "select begin_effect('e1',$tid,'drive_write','OTHER')" >/dev/null 2>&1
ok "T5d same key different request rejected" "$?" 1

# T6 budget: cap 0.25, 3 x 0.10 -> third refused
$P -c "select id from enqueue('bud','{}')" >/dev/null; b=$($P -c "select id from tasks where idem_key='bud'")
r=""; for i in 1 2 3; do r="$r$($P -c "select spend($b,'model','m',0.10)")"; done
ok "T6 budget refuses before overspend" "$r" "ttf"
echo "passed=$pass failed=$fail"
