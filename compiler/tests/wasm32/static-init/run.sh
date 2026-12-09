#!/bin/bash
# A thread-safe static initialiser in a wasm32 program that starts no thread.
# Usage: bash tests/wasm32/static-init/run.sh   (from the repo root; XC=xcc to choose the compiler)
set -e
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BIN="$ROOT/bin/osx"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
XC="${XC:-$BIN/xcc}"
case "$XC" in /*) ;; *) XC="$PWD/$XC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
for O in 0 2; do
    "$XC" -A wasm32 -H "$ROOT" -q -O$O -o p$O "$ROOT/tests/wasm32/static-init/prog.xc"
    OUT="$(node p$O.js)"
    [ "$OUT" = "41 42" ] || { echo "FAIL: -O$O got '$OUT'" >&2; exit 1; }
done
echo "--- static-init: ok ---"
