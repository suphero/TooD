#!/bin/sh
# Copies the line that connects a phone. In TooD: Settings > Connect a server, then paste it.
# An iPhone with the same Apple account can paste what this Mac copied. The line holds the token: keep it private.
set -eu
data="$HOME/Library/Application Support/TooD"
printf '%s %s' "$(cat "$data/cloud-url")" "$(cat "$data/cloud-token")" | pbcopy
echo "Copied. Paste it in TooD under Settings > Connect a server."
