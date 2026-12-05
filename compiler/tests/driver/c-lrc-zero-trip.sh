#!/bin/bash
# c-lrc-zero-trip.sh — an inner store loop is not run when its outer loop runs
# zero times (Csmith 1195499, #1012): loop-reduction-collapse hoisted the
# inner loop out of the outer one without checking the outer loop runs at
# least once. Checks the answer at -O0, -O2 and -O3 against clang -O0.
#
#   bash tests/driver/c-lrc-zero-trip.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-lrc-zero-trip: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
SRC=tests/c/lrc_hoist_zero_trip.c
fail=0
clang -O0 -o "$W/ref" "$SRC" || { echo "FAIL c-lrc-zero-trip: clang does not build it"; exit 1; }
want=$("$W/ref")
for o in 0 2 3; do
    "$XC" -q -O$o -o "$W/x$o" "$SRC" || { echo "FAIL c-lrc-zero-trip: -O$o does not build"; fail=1; continue; }
    got=$("$W/x$o")
    [ "$got" = "$want" ] || { echo "FAIL c-lrc-zero-trip: -O$o printed '$got', clang's '$want'"; fail=1; }
done
[ "$fail" = 0 ] && echo "c-lrc-zero-trip: ok"
exit $fail
