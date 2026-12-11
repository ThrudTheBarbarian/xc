#!/bin/bash
# gpu-matvec.sh — Inference.linear (decode's products) through Par.run as a
# ParMatVecChunk (#927): with f32, bf16 and f16 weights, m = 1..8 and k and n
# with tails, the GPU gives the CPU's bits. Where the program links the
# prebuilt libRuntime (the matrix kernels compiled in), Metal and CUDA run
# them as ParGemmGpu's skinny kernel, its 16-bit weights widened in the
# kernel; otherwise the chunk's own per-element kernel (MSL or PTX), as
# exact. Elsewhere (Vulkan, WebGPU) the chunk has no form and stays on the
# CPU. Both drivers. Skipped without a GPU.
#
#   bash tests/par/gpu-matvec.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
ran=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    timeout 900 "$XC" -q -O2 -H . -o "$W/m.$C" tests/par/gpu-matvec/linear.xc > "$W/b.$C" 2>&1 \
        || { echo "FAIL gpu-matvec ($C): does not build"; head -3 "$W/b.$C"; fail=1; continue; }
    XC_PAR=cpu timeout 600 "$W/m.$C" > "$W/cpu.$C" 2>&1 || { echo "FAIL gpu-matvec ($C): the CPU run failed"; fail=1; continue; }
    XC_PAR=gpu XC_PAR_REPORT=1 timeout 900 "$W/m.$C" > "$W/all.$C" 2>&1
    grep -q 'items on the GPU' "$W/all.$C" || { echo "gpu-matvec ($C): no GPU ran, skipped"; continue; }
    ran=1
    grep -v '^par: ' "$W/all.$C" > "$W/gpu.$C"
    cmp -s "$W/cpu.$C" "$W/gpu.$C" || { echo "FAIL gpu-matvec ($C): the GPU's bits differ from the CPU's"; diff "$W/cpu.$C" "$W/gpu.$C" | head -6; fail=1; continue; }
    sk=$(grep -c 'run skinny' "$W/all.$C")
    if strings -n 8 "$W/m.$C" | grep -q 'libRuntime' && grep -qE 'opened (metal|cuda):' "$W/all.$C"; then
        [ "$sk" -gt 0 ] || { echo "FAIL gpu-matvec ($C): libRuntime linked, but no product ran skinny"; fail=1; continue; }
    fi
    echo "gpu-matvec ($C): ok ($sk skinny runs)"
done
[ $ran = 1 ] || { echo "--- gpu-matvec: skipped (no GPU ran) ---"; exit 0; }
[ $fail = 0 ] && echo "--- gpu-matvec: pass ---" || echo "--- gpu-matvec: FAIL ---"
exit $fail
