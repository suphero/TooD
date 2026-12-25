#!/bin/sh
# Compiles the Blood API to cloud/api.wasm. Needs a wasm-ld as new as Blood's compiler: brew install lld
set -eu
cd "$(dirname "$0")/.."
if [ -z "${BLOOD_WASM_LD:-}" ] && [ -x /opt/homebrew/opt/lld/bin/wasm-ld ]; then
    export BLOOD_WASM_LD=/opt/homebrew/opt/lld/bin/wasm-ld
fi
blood build tood_cloud --target wasm32-unknown-unknown --emit cdylib --release -o cloud/api.wasm
