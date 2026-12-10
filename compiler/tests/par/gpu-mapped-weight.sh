#!/bin/bash
# gpu-mapped-weight.sh — a weight saved to a safetensors file and loaded
# (mapped) again, multiplied on the GPU: on macOS the mapping is in the par
# registry, so Metal binds the weight where it lies (#927), and the product
# is the CPU loop's; again under Metal's API validation layer, which reports
# a misaligned buffer offset. Both drivers. Skipped without a GPU.
#
#   bash tests/par/gpu-mapped-weight.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
ran=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    mkdir -p "$W/$C"
    timeout 900 "$XC" -q -O2 -H . -o "$W/$C/m" tests/par/gpu-mapped-weight/mapped.xc > "$W/b.$C" 2>&1 \
        || { echo "FAIL gpu-mapped-weight ($C): does not build"; head -3 "$W/b.$C"; fail=1; continue; }
    (cd "$W/$C" && XC_PAR=gpu XC_PAR_REPORT=1 timeout 300 ./m > out 2>&1)
    grep -q 'items on the GPU' "$W/$C/out" || { echo "gpu-mapped-weight ($C): no GPU ran, skipped"; continue; }
    ran=1
    grep -q '^wrong elements 0$' "$W/$C/out" || { echo "FAIL gpu-mapped-weight ($C):"; grep -v '^par:' "$W/$C/out" | head -4; fail=1; continue; }
    if [ "$PLAT" = osx ]; then
        grep -q '^par: 4198320 bytes shared in place' "$W/$C/out" \
            || { echo "FAIL gpu-mapped-weight ($C): the mapped weight was not bound in place"; grep 'shared in place' "$W/$C/out" | head -4; fail=1; continue; }
        (cd "$W/$C" && MTL_DEBUG_LAYER=1 XC_PAR=gpu timeout 300 ./m > dbg 2>&1)
        grep -q '^wrong elements 0$' "$W/$C/dbg" \
            || { echo "FAIL gpu-mapped-weight ($C): under the Metal validation layer:"; grep -v 'Validation Enabled' "$W/$C/dbg" | head -4; fail=1; continue; }
    fi
    echo "gpu-mapped-weight ($C): ok"
done
[ $ran = 1 ] || { echo "--- gpu-mapped-weight: skipped (no GPU ran) ---"; exit 0; }
[ $fail = 0 ] && echo "--- gpu-mapped-weight: pass ---" || echo "--- gpu-mapped-weight: FAIL ---"
exit $fail
