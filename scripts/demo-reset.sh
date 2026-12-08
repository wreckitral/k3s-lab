#!/usr/bin/env bash
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/k3s-lab.yaml}
cd "$(dirname "$0")/.."
k() { kubectl -n blog "$@"; }

read -rp "This DELETES both databases. Type yes to continue: " answer
[ "$answer" = yes ] || { echo "nothing changed"; exit 1; }

echo "== remove the old databases"
k delete subscriptions.postgresql.cnpg.io blog-sub --ignore-not-found
k delete publications.postgresql.cnpg.io blog-pub --ignore-not-found
k delete clusters.postgresql.cnpg.io blog-db-18 blog-db --ignore-not-found --wait=true

echo "== fresh PostgreSQL 16"
k apply -f k8s/database/cluster.yaml
k wait --for=condition=Ready clusters.postgresql.cnpg.io/blog-db --timeout=10m
k delete job blog-migrate blog-migrate-18 --ignore-not-found
k apply -k k8s/app
k wait --for=condition=complete job/blog-migrate --timeout=5m

echo "== point PgBouncer and the app at it (the new database has new passwords)"
k apply -f k8s/upgrade/pgbouncer.yaml -f k8s/upgrade/loadtest-service.yaml
bash scripts/pgbouncer-config.sh blog-db
k rollout restart deployment pgbouncer
k rollout status deployment pgbouncer --timeout=5m
k rollout restart deployment blog
k rollout status deployment blog --timeout=5m
sleep 10

echo "== test data"
API=http://192.168.150.11:30080 bash scripts/seed.sh 100

echo "== empty PostgreSQL 18"
k apply -f k8s/database/cluster-18.yaml
k wait --for=condition=Ready clusters.postgresql.cnpg.io/blog-db-18 --timeout=10m
k apply -f k8s/database/migrate-18.yaml
k wait --for=condition=complete job/blog-migrate-18 --timeout=5m

echo "== ready for the demo"
bash scripts/fingerprint.sh
echo "-- PostgreSQL 18 (should be empty)"
POD=blog-db-18-1 bash scripts/fingerprint.sh
