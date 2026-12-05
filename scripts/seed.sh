#!/usr/bin/env bash
# usage: ./seed.sh [number-of-posts]
# creates one user and some posts through the app's own API.
# needs this running in another window, kubectl -n blog port-forward svc/blog 8080:80
set -euo pipefail

count=${1:-100}
api=${API:-http://localhost:8080}
email="seed-$(date +%s)@example.com"
password=$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')   # throwaway, new on every run

send() { curl -sS --fail-with-body -H 'Content-Type: application/json' "$@"; }
login="{\"email\":\"$email\",\"password\":\"$password\"}"

send -d "$login" "$api/api/auth/register" >/dev/null
token=$(send -d "$login" "$api/api/auth/login" | sed -n 's/.*"token": *"\([^"]*\)".*/\1/p')
[ -n "$token" ] || { echo "ERROR: login returned no token" >&2; exit 1; }

for i in $(seq 1 "$count"); do
  send -H "Authorization: Bearer $token" \
    -d "{\"title\":\"Post $i\",\"body\":\"Seed post number $i\"}" \
    "$api/api/posts" >/dev/null
done
echo "Created user $email and $count posts"

