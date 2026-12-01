#!/bin/bash
# c-vec-incl-bound.sh — a loop whose guard is `i <= N`, N a constant (N + 1
# trips), is not vectorised as if it were `i < N` (Csmith 1949). C's
# `for (i = 0; i <= 8; i++)` over a 9-element array reached the vectoriser
# as `ICmp ULE %i, 8` (an i64 counter, which simplify's `<=`-to-`<` leaves),
# the constant 8 was read as the trip, and the in-place map, the sum, the max
# and the count each ran a third 4-lane step past the array. Checks every
# answer, with the array that follows (an overwrite shows there), at -O0,
# -O2 and -O3 against clang -O0.
#
#   bash tests/driver/c-vec-incl-bound.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-vec-incl-bound: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
SRC=tests/c/vec_incl_bound.c
fail=0
clang -O0 -o "$W/ref" "$SRC" || { echo "FAIL c-vec-incl-bound: clang does not build it"; exit 1; }
want=$("$W/ref")
for o in 0 2 3; do
    "$XC" -q -O$o -o "$W/x$o" "$SRC" || { echo "FAIL c-vec-incl-bound: -O$o does not build"; fail=1; continue; }
    got=$("$W/x$o")
    [ "$got" = "$want" ] || { echo "FAIL c-vec-incl-bound: -O$o printed '$got', clang's '$want'"; fail=1; }
done
[ "$fail" = 0 ] && echo "c-vec-incl-bound: ok"
exit $fail
