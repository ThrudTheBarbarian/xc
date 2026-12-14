#!/bin/bash
# auto-ptr-dep.sh — --par-style=auto leaves serial a loop that reads and
# writes an element of a pointer at an index computed from data (#1510): a
# global pointer, a pointer field of a global object, an ivar pointer in a
# method, and a local copy of a pointer, as it does for a global array. Such
# a loop became a racing block and lost updates. tests/par/auto-ptr/dep.xc
# holds the loops (L1-L5, and L7, which only writes through a data index) and
# a plain element map (L6), which still becomes a block. L8-L11 spell the
# step `b = b + 1` and `b = b + (u32)1`, which must not change the decision
# (L8, L9 serial; L10, L11 blocks). -Wpar-auto must say so, and the build
# must give the serial build's answer on every one of RUNS runs under
# XC_PAR=threads.
#
#   XC=bin/osx/xcc-xc bash tests/par/auto-ptr-dep.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
RUNS=${RUNS:-1000}
SRC=tests/par/auto-ptr/dep.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
# The reference: every tagged loop marked :serial.
sed -E 's|\)( +// L[0-9])|) : serial\1|' "$SRC" > "$W/ser.xc"
"$XC" -q -O2 -H . -o "$W/ser" "$W/ser.xc" > "$W/ser.log" 2>&1 || { echo "FAIL auto-ptr-dep: the serial copy does not build"; head -3 "$W/ser.log"; exit 1; }
want=$("$W/ser")
"$XC" -O2 -Wpar-auto -H . -o "$W/auto" "$SRC" > "$W/auto.log" 2>&1 || { echo "FAIL auto-ptr-dep: does not build"; head -3 "$W/auto.log"; exit 1; }
for t in 1 2 3 4 5 6 7 8 9 10 11; do
    ln=$(grep -n "// L$t\$" "$SRC" | cut -d: -f1)
    became=$(grep -c "dep.xc:$ln:[0-9]*:.*became a 'par' block" "$W/auto.log")
    if [ $t = 6 ] || [ $t = 10 ] || [ $t = 11 ]; then
        [ "$became" -ge 1 ] || { echo "FAIL auto-ptr-dep: L$t (line $ln), a plain map, did not become a block"; fail=1; }
    else
        [ "$became" = 0 ] || { echo "FAIL auto-ptr-dep: L$t (line $ln) became a block"; grep "dep.xc:$ln:" "$W/auto.log" | sed 's/^.*warning: /    /'; fail=1; }
        grep -q "dep.xc:$ln:[0-9]*:.*\(a scan, not a par\|runs serially\)" "$W/auto.log" \
            || { echo "FAIL auto-ptr-dep: L$t (line $ln) has no -Wpar-auto reason"; grep "dep.xc:$ln:" "$W/auto.log" | sed 's/^.*warning: /    /'; fail=1; }
    fi
done
bad=0
for r in $(seq 1 "$RUNS"); do
    got=$(XC_PAR=threads "$W/auto" 2>/dev/null)
    [ "$got" = "$want" ] || bad=$((bad + 1))
done
[ $bad = 0 ] || { echo "FAIL auto-ptr-dep: $bad of $RUNS runs under XC_PAR=threads gave a wrong answer"; fail=1; }
[ $fail = 0 ] && echo "--- auto-ptr-dep: pass ($RUNS runs, L1-L5 and L7-L9 serial, L6, L10 and L11 blocks) ---" || echo "--- auto-ptr-dep: FAIL ---"
exit $fail
