#!/bin/sh
# Builds the Worker and checks it with real requests against a throwaway copy on this Mac.
set -eu
cd "$(dirname "$0")"
./build.sh
tmp=$(mktemp -d)
token=$(openssl rand -hex 32)
printf 'TOOD_TOKEN=%s\n' "$token" > "$tmp/env"
wrangler dev --port 8799 --ip 127.0.0.1 --persist-to "$tmp/state" --env-file "$tmp/env" > "$tmp/log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || :; rm -rf "$tmp"' EXIT
for _ in $(seq 1 60); do
    curl -s -o /dev/null http://127.0.0.1:8799/ && break
    kill -0 $pid 2>/dev/null || break
    sleep 0.5
done
node test.mjs http://127.0.0.1:8799 "$token" || { tail -20 "$tmp/log"; exit 1; }
