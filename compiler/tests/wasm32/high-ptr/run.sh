#!/bin/bash
# #2180: pointers and lengths above 2 GB through the wasm32 loader's host
# imports. prog.xc allocates about 2.05 GB, so every later allocation — the
# strings, buffers and sync words it hands to the host — is above 2^31, and
# exercises console logging, Files (path and contents), the environment,
# random fill, the clock, atomics, mutex, cond and semaphore there. Run under
# node at -O0 and -O2; the logged line must appear too.
# Usage: bash tests/wasm32/high-ptr/run.sh   (from compiler/; XC=... to choose the compiler)
set -e
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
BIN="$ROOT/bin/osx"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
XC="${XC:-$BIN/xcc-xc}"
case "$XC" in /*) ;; *) XC="$PWD/$XC" ;; esac
command -v node > /dev/null || { echo "high-ptr: skipped (no node)"; exit 0; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
D="$ROOT/tests/wasm32/high-ptr"
cd "$TMP"
fail=0
for O in 0 2; do
    if "$XC" -A wasm32 -H "$ROOT" -q -O$O -o h$O "$D/prog.xc" > b.log 2>&1; then
        out="$(XCC_HIGH_PTR_TEST=hello-env node h$O.js 2>&1 || true)"
        if printf '%s\n' "$out" | grep -qx 'high-ptr log ok' && \
           printf '%s\n' "$out" | grep -qx 'high-ptr: ok'; then
            echo "PASS high-ptr -O$O"
        else
            echo "FAIL high-ptr -O$O: $out"; fail=1
        fi
    else
        echo "FAIL high-ptr -O$O: does not build"; sed 's/^/  /' b.log | head -10; fail=1
    fi
done
exit $fail
