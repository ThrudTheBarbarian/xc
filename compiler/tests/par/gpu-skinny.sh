#!/bin/bash
# gpu-skinny.sh — tensor matmul products of at most 8 rows on the GPU run as
# ParGemmGpu's skinny kernel (#927) and give the CPU's bits: m = 1..8, k and
# n with tails (1, 17, 1000, 4099; 5, 300, 2051), a [k, n] weight and a
# transposed [n, k] one. Where the GPU has no skinny kernel yet (only Metal
# has one), the bits must match as well, from the tiles. Skipped without a GPU.
#
#   bash tests/par/gpu-skinny.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
timeout 900 "$XC" -q -O2 -H . -o "$W/s" tests/par/gpu-skinny/shapes.xc > "$W/b" 2>&1 \
    || { echo "FAIL gpu-skinny: does not build"; head -3 "$W/b"; exit 1; }
XC_PAR=cpu timeout 600 "$W/s" > "$W/cpu" 2>&1 || { echo "FAIL gpu-skinny: the CPU run failed"; exit 1; }
XC_PAR=gpu XC_PAR_REPORT=1 timeout 600 "$W/s" > "$W/gpu.all" 2>&1
grep -v '^par: ' "$W/gpu.all" > "$W/gpu"
if ! grep -q 'items on the GPU' "$W/gpu.all"; then
    echo "--- gpu-skinny: skipped (no GPU ran) ---"; exit 0
fi
cmp -s "$W/cpu" "$W/gpu" || { echo "FAIL gpu-skinny: the GPU's bits differ from the CPU's"; diff "$W/cpu" "$W/gpu" | head -6; exit 1; }
if [ "$PLAT" = osx ]; then
    grep -q 'run skinny' "$W/gpu.all" || { echo "FAIL gpu-skinny: no product ran skinny on Metal"; exit 1; }
fi
echo "--- gpu-skinny: pass ($(grep -c 'run skinny' "$W/gpu.all") skinny runs) ---"
