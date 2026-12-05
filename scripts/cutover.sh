#!/usr/bin/env bash
# Moves the app from PostgreSQL 16 to 18:
#   pause PgBouncer -> wait until 18 has every change -> repoint -> resume
# If anything fails before the switch, PgBouncer resumes on 16.
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/k3s-lab.yaml}
here=$(cd "$(dirname "$0")" && pwd)

old() { kubectl -n blog exec blog-db-1 -c postgres -- psql -d blog -qtA -v ON_ERROR_STOP=1 -c "$1"; }
bouncer() { kubectl -n blog exec deploy/pgbouncer -- "$@"; }
admin() { bouncer psql -h /tmp -p 5432 -U pgbouncer -d pgbouncer -qtA -v ON_ERROR_STOP=1 -c "$1"; }
now() { date +%s%3N; }

echo "== checks"
[ "$(old "select count(*) from pg_replication_slots where slot_name = 'blog_sub' and active")" = 1 ] ||
  { echo "STOP: replication from 16 to 18 is not running" >&2; exit 1; }
direct=$(old "select count(*) from pg_stat_activity where usename = 'blog' and backend_type = 'client backend' and pid <> pg_backend_pid()")
echo "connections to 16 as 'blog' (should only be PgBouncer's): $direct"
admin "show version"

echo "== prepare the new settings (the app is not affected yet)"
new_ini=$(mktemp)
backup=$(mktemp)
kubectl -n blog get secret pgbouncer-config -o jsonpath='{.data.pgbouncer\.ini}' | base64 -d > "$backup"
switched=no
paused=no
prepared=no
cleanup() {
  if [ "$paused" = yes ]; then
    if [ "$switched" = no ]; then
      echo "!! failed before the switch: going back to PostgreSQL 16" >&2
      kubectl -n blog exec -i deploy/pgbouncer -- sh -c 'cat > /tmp/pgb/pgbouncer.ini' < "$backup" || true
      admin "reload" || true
      INI_OUT= bash "$here/pgbouncer-config.sh" blog-db >/dev/null || true
    fi
    admin "resume blog" || true
  elif [ "$switched" = no ] && [ "$prepared" = yes ]; then
    INI_OUT= bash "$here/pgbouncer-config.sh" blog-db >/dev/null || true
  fi
  rm -f "$new_ini" "$backup"
}
trap cleanup EXIT

# also updates the stored secret, so a restarted PgBouncer comes up on 18
prepared=yes
INI_OUT="$new_ini" bash "$here/pgbouncer-config.sh" blog-db-18 >/dev/null
kubectl -n blog exec -i deploy/pgbouncer -- sh -c 'cat > /tmp/pgb/next.ini' < "$new_ini"

echo "== PAUSE"
start=$(now)
paused=yes
bouncer timeout 15 psql -h /tmp -p 5432 -U pgbouncer -d pgbouncer -qtA -v ON_ERROR_STOP=1 -c "pause blog"

target=$(old "select pg_current_wal_lsn()")
echo "waiting until 18 has everything up to $target"
caught_up=f
for _ in $(seq 1 40); do
  caught_up=$(old "select confirmed_flush_lsn >= '$target' from pg_replication_slots where slot_name = 'blog_sub'")
  [ "$caught_up" = t ] && break
  sleep 0.25
done
[ "$caught_up" = t ] || { echo "STOP: 18 did not catch up in time" >&2; exit 1; }

echo "== switch and RESUME"
bouncer cp /tmp/pgb/next.ini /tmp/pgb/pgbouncer.ini
admin "reload"
switched=yes
admin "resume blog"
paused=no
echo "paused for about $(( $(now) - start )) ms"
admin "show databases" | grep '^blog'
