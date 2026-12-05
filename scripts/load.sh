#!/usr/bin/env bash
# usage: ./load.sh            runs until Ctrl+C
# Writes a post, then reads the list, over and over, and counts every failure.
set -uo pipefail
api=${API:-http://192.168.150.11:30080}
email="load-$(date +%s)@example.com"
password=$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')
login="{\"email\":\"$email\",\"password\":\"$password\"}"
json=(-H 'Content-Type: application/json')

curl -sS --fail-with-body "${json[@]}" -d "$login" "$api/api/auth/register" >/dev/null || exit 1
token=$(curl -sS "${json[@]}" -d "$login" "$api/api/auth/login" | sed -n 's/.*"token": *"\([^"]*\)".*/\1/p')
[ -n "$token" ] || { echo "ERROR: login returned no token" >&2; exit 1; }

total=0 failed=0 writes=0 slowest=0
summary() {
  echo
  echo "requests=$total failed=$failed posts_created=$writes slowest_ms=$slowest user=$email"
  exit 0
}
trap summary INT TERM

check() { # $1 = expected status, rest = curl arguments
  local want=$1 out code ms; shift
  out=$(curl -s -o /dev/null -m 30 -w '%{http_code} %{time_total}' "$@")
  code=${out%% *}
  ms=$(awk -v t="${out##* }" 'BEGIN{printf "%d", t*1000}')
  total=$((total+1))
  (( ms > slowest )) && slowest=$ms
  if [ "$code" != "$want" ]; then
    failed=$((failed+1)); echo "$(date +%T) FAILED got $code after ${ms}ms"; return 1
  fi
  (( ms > 1000 )) && echo "$(date +%T) slow: ${ms}ms"
  return 0
}

echo "load running against $api, Ctrl+C to stop"
while true; do
  check 201 "${json[@]}" -H "Authorization: Bearer $token" \
    -d "{\"title\":\"load $total\",\"body\":\"zero downtime test\"}" "$api/api/posts" && writes=$((writes+1))
  check 200 -H "Authorization: Bearer $token" "$api/api/posts"
  (( total % 50 == 0 )) && echo "$(date +%T) requests=$total failed=$failed"
  sleep 0.1
done
