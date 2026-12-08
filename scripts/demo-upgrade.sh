#!/usr/bin/env bash
# replicate 16 to 18, switch under load, compare every row.
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/k3s-lab.yaml}
cd "$(dirname "$0")/.."
k() { kubectl -n blog "$@"; }
sql() { k exec "$1" -c postgres -- psql -d blog -qtA -v ON_ERROR_STOP=1 -c "set timezone='UTC'" -c "$2"; }

echo "== 1. start copying from 16 to 18"
sql blog-db-1 'alter role blog replication'
k apply -f k8s/upgrade/publication.yaml -f k8s/upgrade/subscription.yaml

echo "== 2. wait for the first full copy"
for _ in $(seq 1 120); do
  state=$(sql blog-db-18-1 "select count(*) > 0 and bool_and(srsubstate = 'r') from pg_subscription_rel" || true)
  [ "$state" = t ] && break
  sleep 2
done
[ "$state" = t ] || { echo "STOP: the first copy did not finish" >&2; exit 1; }
bash scripts/fingerprint.sh
POD=blog-db-18-1 bash scripts/fingerprint.sh

echo
read -rp "== 3. start 'bash scripts/load.sh' in another window, wait 20 seconds, press Enter "
bash scripts/cutover.sh

echo
read -rp "== 4. wait 20 seconds, press Ctrl+C in the load window, then press Enter "
for t in users posts; do
  sql blog-db-1 "select t::text from $t t" | sort > "/tmp/old.$t"
  sql blog-db-18-1 "select t::text from $t t" | sort > "/tmp/new.$t"
  echo "$t: rows on 16 missing or different on 18: $(comm -23 "/tmp/old.$t" "/tmp/new.$t" | wc -l)"
done
echo "load test posts now on 18: $(sql blog-db-18-1 "select count(*) from posts where title like 'load %'")"
