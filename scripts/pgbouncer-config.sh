#!/usr/bin/env bash
# usage: ./pgbouncer-config.sh blog-db        (PgBouncer points at PostgreSQL 16)
#        ./pgbouncer-config.sh blog-db-18     (PgBouncer points at PostgreSQL 18)
# Builds the PgBouncer settings from the passwords CloudNativePG generated and
# stores them as Kubernetes secrets. Nothing secret is written into the repo.
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/k3s-lab.yaml}

target=${1:?say which cluster: blog-db or blog-db-18}
password() { kubectl -n blog get secret "$1-app" -o jsonpath='{.data.password}' | base64 -d; }
app_password=$(password blog-db)        # what the app uses to log in to PgBouncer
server_password=$(password "$target")   # what PgBouncer uses to log in to PostgreSQL

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

cat > "$dir/pgbouncer.ini" <<INI
[databases]
blog = host=$target-rw port=5432 dbname=blog user=blog password=$server_password

[pgbouncer]
listen_addr = 0.0.0.0
listen_port = 5432
unix_socket_dir = /tmp
auth_type = scram-sha-256
auth_file = /tmp/pgb/userlist.txt
; a server connection is held only for one transaction, so PAUSE finishes fast
pool_mode = transaction
; the app's Go driver uses prepared statements
max_prepared_statements = 200
max_client_conn = 200
default_pool_size = 20
ignore_startup_parameters = extra_float_digits
INI
printf '"blog" "%s"\n' "$app_password" > "$dir/userlist.txt"

save() { kubectl -n blog create secret generic "$@" --dry-run=client -o yaml | kubectl apply -f -; }
save pgbouncer-config --from-file="$dir/pgbouncer.ini" --from-file="$dir/userlist.txt"
save blog-db-pooled --from-literal=uri="postgresql://blog:$app_password@pgbouncer:5432/blog?sslmode=disable"

# cutover.sh asks for a copy of the new settings
if [ -n "${INI_OUT:-}" ]; then cp "$dir/pgbouncer.ini" "$INI_OUT"; fi
