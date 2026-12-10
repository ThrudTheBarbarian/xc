#!/bin/bash
# gpu-buffer-reuse.sh — a GPU product's weight freed and a new one of its size
# made at once, sixteen times, with different data each time (most land at an
# address used before): every product must use the data its weight holds
# then. On macOS the GPU keeps a no-copy buffer per page-aligned block until
# the block is freed (#927), and the run is repeated under Metal's API
# validation layer. Skipped without a GPU.
#
#   bash tests/par/gpu-buffer-reuse.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
# Both drivers, as the other par scripts run (XCS: another list).
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
ran=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    timeout 900 "$XC" -q -O2 -H . -o "$W/r.$C" tests/par/gpu-buffer-reuse/reuse.xc > "$W/b.$C" 2>&1 \
        || { echo "FAIL gpu-buffer-reuse ($C): does not build"; head -3 "$W/b.$C"; fail=1; continue; }
    XC_PAR=gpu XC_PAR_REPORT=1 timeout 600 "$W/r.$C" > "$W/out.$C" 2>&1
    grep -q 'items on the GPU' "$W/out.$C" || { echo "gpu-buffer-reuse ($C): no GPU ran, skipped"; continue; }
    ran=1
    grep -q '^wrong elements 0$' "$W/out.$C" || { echo "FAIL gpu-buffer-reuse ($C):"; grep -v '^par:' "$W/out.$C" | head -4; fail=1; continue; }
    if [ "$PLAT" = osx ]; then
        MTL_DEBUG_LAYER=1 XC_PAR=gpu timeout 600 "$W/r.$C" > "$W/dbg.$C" 2>&1
        grep -q '^wrong elements 0$' "$W/dbg.$C" \
            || { echo "FAIL gpu-buffer-reuse ($C): under the Metal validation layer:"; grep -v 'Validation Enabled' "$W/dbg.$C" | head -4; fail=1; continue; }
    fi
    echo "gpu-buffer-reuse ($C): ok ($(grep -o 'used before: [0-9]* of 16' "$W/out.$C"))"
done
[ $ran = 1 ] || { echo "--- gpu-buffer-reuse: skipped (no GPU ran) ---"; exit 0; }
[ $fail = 0 ] && echo "--- gpu-buffer-reuse: pass ---" || echo "--- gpu-buffer-reuse: FAIL ---"
exit $fail
