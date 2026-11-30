#!/bin/bash
# c-sret-params.sh — a C function returning a struct of more than 16 bytes,
# with narrow integer parameters beside pointers (2026-11-30). On arm64 the
# result pointer arrives in x8 and the other parameters from x0; the register
# allocator homed parameter k in xk as if it counted, so the prologue's copies
# overwrote a pointer with the byte before it, and the store through it
# faulted. Found by Csmith (seeds 1005 and 1175). Built at -O0 and -O2.
#
#   bash tests/driver/c-sret-params.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-sret-params: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
want="5 255 2 3
2 -3 4 5
50 1 211 6 7
253 -1 549 47 9"
for O in 0 2; do
    "$XC" -q -O$O -o "$W/s$O" tests/c/sret_params.c || { echo "FAIL c-sret-params: does not build at -O$O"; exit 1; }
    got=$("$W/s$O" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-sret-params -O$O: printed '$got', want '$want'"; exit 1; }
done
echo "c-sret-params: ok"
