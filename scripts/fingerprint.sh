#!/usr/bin/env bash
# usage: ./fingerprint.sh
# prints the Postgres version, then row count and checksum per table
# run before and after an upgrade, everything except the version should match.
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/k3s-lab.yaml}

kubectl -n blog exec ${POD:-blog-db-1} -c postgres -- psql -d blog -qtA -v ON_ERROR_STOP=1 \
  -c "set timezone = 'UTC'" \
  -c "select 'version', current_setting('server_version')" \
  -c "select 'users', count(*), md5(coalesce(string_agg(t::text, ',' order by id), '')) from users t" \
  -c "select 'posts', count(*), md5(coalesce(string_agg(t::text, ',' order by id), '')) from posts t" \
  -c "select 'schema', version, dirty from schema_migrations"

