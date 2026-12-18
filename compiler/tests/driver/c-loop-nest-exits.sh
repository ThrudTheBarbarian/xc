#!/bin/bash
# c-loop-nest-exits.sh — loop nests whose innermost loop also leaves through
# `break` (#1713, #1719). At -O2 one gave a wrong counter (an inner loop that
# leaves from its body was hoisted as if it had one exit), and one crashed the
# arm64 back end (a one-block body that the break also enters was unrolled and
# spliced out from under that branch). Compared with clang at -O0, -O2, -O3.
#
#   bash tests/driver/c-loop-nest-exits.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-loop-nest-exits: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
want="hoisted 20
unrolled 27
csmith_18 69 7"
fail=0
for O in 0 2 3; do
    "$XC" -q -O$O -o "$W/o" tests/c/loop_nest_exits.c > "$W/err" 2>&1 \
        || { echo "FAIL c-loop-nest-exits -O$O: does not build"; tail -3 "$W/err"; fail=1; continue; }
    got=$("$W/o" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-loop-nest-exits -O$O: printed"; echo "$got"; fail=1; }
done
[ $fail = 0 ] && echo "c-loop-nest-exits: ok"
exit $fail
