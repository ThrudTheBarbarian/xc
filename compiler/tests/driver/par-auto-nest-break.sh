#!/bin/bash
# par-auto-nest-break.sh — a nest whose inner loop has a break or continue
# keeps that loop when --par-style=auto makes the outer one a par block
# (#2151). tests/fixtures/par_auto_nest_break.xc, built for the host at -O0
# to -O3 under each goal, run on the CPU on 1 and 3 threads: each run prints
# what the fixture expects. The quick leg runs it on arm64 macOS and x86-64
# Linux.
#
#   bash tests/driver/par-auto-nest-break.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/fixtures/par_auto_nest_break
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for o in 0 1 2 3; do
    for g in speed accuracy; do
        if ! perl -e 'alarm 600; exec @ARGV' "$XC" -q -O$o -fgoal=$g -H . -o "$W/p" $F.xc > "$W/build" 2>&1; then
            echo "FAIL par-auto-nest-break: -O$o -fgoal=$g does not build"; head -3 "$W/build"; fail=1; continue
        fi
        for t in 1 3; do
            XC_PAR=cpu XC_PAR_THREADS=$t perl -e 'alarm 60; exec @ARGV' "$W/p" > "$W/out" 2>&1
            cmp -s "$W/out" $F.expected.out || { echo "FAIL par-auto-nest-break: -O$o -fgoal=$g, $t threads:"; diff "$W/out" $F.expected.out | head -6; fail=1; }
        done
    done
done
[ $fail = 0 ] && echo "par-auto-nest-break: ok"
exit $fail
