#!/bin/sh
# Builds, checks and publishes TooD's server to your Cloudflare account. Needs `wrangler login` once.
# The token is made here on the first run and kept in ~/Library/Application Support/TooD/cloud-token.
set -eu
cd "$(dirname "$0")"
data="$HOME/Library/Application Support/TooD"
umask 077
mkdir -p "$data"
[ -s "$data/cloud-token" ] || openssl rand -hex 32 > "$data/cloud-token"
./test.sh
secret=$(mktemp)
trap 'rm -f "$secret"' EXIT
printf 'TOOD_TOKEN=%s\n' "$(cat "$data/cloud-token")" > "$secret"
# The Worker is called "tood", or what is in the cloud-name file, if you want another name.
name=$(cat "$data/cloud-name" 2>/dev/null || echo tood)
wrangler deploy --name "$name" --secrets-file "$secret" | tee "$data/cloud-log"
url=$(grep -oE 'https://[a-z0-9.-]+\.workers\.dev' "$data/cloud-log" | head -1)
[ -n "$url" ] && echo "$url" > "$data/cloud-url"
echo "Run cloud/pair.sh to connect a phone."
