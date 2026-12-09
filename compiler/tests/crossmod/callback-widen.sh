#!/bin/bash
# callback-widen.sh — a free function given to a library as a `^` callback
# (#1249). A plain function where a `^` is wanted is widened to { fn,
# __bm_tramp_<sig> }, and whether a pair was widened was told by comparing its
# code word with the trampoline; each module has its own trampoline, so the
# library took the client's widened function for a receiver, registered its
# code address as an object, and crashed. The receiver word of a widened
# function is now tagged ((fn << 1) | 1) and the trampoline shifts it back.
#
# libCbLib (cblib.xc) stores a callback in a field and calls it; cbclient.xc
# gives it a bound method and then a free function. Headless. Every pairing of
# the two compilers in XCCS builds the library and the client (arm64 macOS).
#
#   bash tests/crossmod/callback-widen.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"
T="$ROOT/tests/crossmod"
XCCS=${XCCS:-"xcc xcc-xc"}
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "callback-widen: skipped (runs on arm64 macOS)"; exit 0; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
WANT=$'bound x 6\nset free\nfree x 1 2 3'
fail=0
for lc in $XCCS; do
    for cc in $XCCS; do
        d="$TMP/$lc-$cc"; mkdir -p "$d"
        if ! ( cd "$d" && "$BIN/$lc" --emit-lib -A arm64 -H "$ROOT" -q -o libCbLib.dylib "$T/cblib.xc" ) > "$d/out.txt" 2>&1; then
            echo "FAIL  library by $lc: $(head -c 300 "$d/out.txt")"; fail=1; continue
        fi
        if ! ( cd "$d" && "$BIN/$cc" -A arm64 -H "$ROOT" -q -L . -o client "$T/cbclient.xc" ) > "$d/out.txt" 2>&1; then
            echo "FAIL  client by $cc: $(head -c 300 "$d/out.txt")"; fail=1; continue
        fi
        got=$(cd "$d" && ./client 2>&1); rc=$?
        if [ "$got" = "$WANT" ] && [ $rc = 0 ]; then echo "ok    library $lc, client $cc"
        else echo "FAIL  library $lc, client $cc: exit $rc, printed '$got'"; fail=1; fi
    done
done
[ "$fail" = 0 ] && echo "callback-widen: ok" || echo "callback-widen: FAILED"
exit $fail
