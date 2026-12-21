#!/bin/bash
# chain-loop.sh — which time-step loops the compiler links into a chain (#862),
# with both compilers: in tests/fixtures/par_chain_loop.xc only the loop whose
# body is blocks alone and whose header touches no array has its last block
# (linkBack) linked round to the next iteration (-Wpar-auto names it, and
# Par.chainEnd follows the loop once); a loop whose body or condition reads an
# array, or whose block sits under an `if`, is not. -fno-par-chain links
# nothing. The output is the fixture's on the CPU and on the GPU, with chains
# and without.
#
#   bash tests/par/chain-loop.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
F=tests/fixtures/par_chain_loop
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL chain-loop: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 -H . -Wpar-auto -o "$W/p.$C" $F.xc > "$W/w.$C" 2>&1 || { FAIL "$C: does not build"; head -3 "$W/w.$C"; continue; }
    sed 's/\x1b\[[0-9;]*m//g' "$W/w.$C" | grep "next iteration run as a chain" > "$W/l.$C"
    [ "$(wc -l < "$W/l.$C" | tr -d ' ')" = 1 ] && grep -q "'linkBack'" "$W/l.$C" \
        || { FAIL "$C: the loops linked are not linkBack's alone"; cat "$W/l.$C"; }
    "$XC" -q -O2 -H . -Wpar-auto -fno-par-chain -o "$W/n.$C" $F.xc > "$W/wn.$C" 2>&1 || { FAIL "$C: does not build with -fno-par-chain"; continue; }
    grep -q "next iteration run as a chain" "$W/wn.$C" && FAIL "$C: -fno-par-chain still links a loop"
    "$XC" -q -O0 -H . -S -o "$W/s.$C.s" $F.xc > /dev/null 2>&1
    ne=$(grep -cE '^[[:space:]]+(bl|call)[[:space:]]+_?Par\$chainEnd$' "$W/s.$C.s")
    [ "$ne" = 1 ] || FAIL "$C: Par.chainEnd is called $ne times, not once"
    for b in p n; do
        for dev in cpu gpu; do
            XC_PAR=$dev "$W/$b.$C" > "$W/o.$b.$dev" 2>&1
            cmp -s "$W/o.$b.$dev" $F.expected.out || { FAIL "$C ($b, $dev): output differs"; diff "$W/o.$b.$dev" $F.expected.out | head -4; }
        done
    done
    [ $fail = 0 ] && echo "chain-loop ($C): ok"
done
[ $fail = 0 ] && echo "--- chain-loop: pass ---" || echo "--- chain-loop: FAIL ---"
exit $fail
