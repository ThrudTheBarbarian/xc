#!/bin/bash
# f4-tiles.sh — a block writing f4 elements (two to a byte) whose range the
# CPU threads take as tiles (#824). The tile queue's CPU worker cut a tile
# across its lanes in equal parts, so a part could start on an odd item and
# two lanes wrote one byte at once, losing an element in most runs. Each part
# now starts on the block's parity, as on the direct CPU path.
# tests/fixtures/par_f4_gpu.xc, built by both compilers, runs REPEAT times
# (default 10) with the CPU pool as the only tile worker (XC_PAR_WORKERS=cpu)
# and with every device (XC_PAR=all); every run gives its expected output.
#
#   [REPEAT=10] bash tests/par/f4-tiles.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REPEAT=${REPEAT:-10}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/fixtures/par_f4_gpu.xc
E=tests/fixtures/par_f4_gpu.expected.out
fail=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -H . -o "$W/p.$C" "$F" > "$W/b" 2>&1 || { echo "FAIL f4-tiles ($C): no build: $(head -c 300 "$W/b")"; fail=1; continue; }
    for env in XC_PAR_WORKERS=cpu XC_PAR=all; do
        bad=""
        for i in $(seq 1 "$REPEAT"); do
            mkdir -p "$W/st.$C.$i"
            env $env XCC_SETTINGS_DIR="$W/st.$C.$i" timeout 120 "$W/p.$C" > "$W/o" 2> /dev/null
            grep -v '^par:' "$W/o" | cmp -s - "$E" || bad="$bad $i"
        done
        [ -z "$bad" ] || { echo "FAIL f4-tiles ($C, $env): runs$bad of $REPEAT differ"; fail=1; }
    done
done
[ $fail = 0 ] && echo "--- f4-tiles: ok ---"
exit $fail
