#!/bin/bash
# gpu-call-cost.sh — what one small product costs on the GPU (#2189):
# Inference.linear at decode's shape, x [1, 2048] by a bf16 weight
# [1024, 2048], under XC_PAR=gpu, one call at a time with its result read
# before the next, in the k order and in the 64 lanes. The median call must
# stay under BOUND_US (2000 us by default, some ten times what arm64 macOS
# takes now; it took 4.5 ms before), and its bits must be the CPU's. Both
# drivers. Skipped without a GPU.
#
#   bash tests/par/gpu-call-cost.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
BOUND_US=${BOUND_US:-2000}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
ran=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    timeout 900 "$XC" -q -O2 -H . -o "$W/m.$C" tests/par/gpu-call-cost/cost.xc > "$W/b.$C" 2>&1 \
        || { echo "FAIL gpu-call-cost ($C): does not build"; head -3 "$W/b.$C"; fail=1; continue; }
    XC_PAR=cpu timeout 600 "$W/m.$C" > "$W/cpu.$C" 2>&1 || { echo "FAIL gpu-call-cost ($C): the CPU run failed"; fail=1; continue; }
    XC_PAR=gpu XC_PAR_REPORT=1 timeout 600 "$W/m.$C" > "$W/all.$C" 2>&1
    grep -q 'items on the GPU' "$W/all.$C" || { echo "gpu-call-cost ($C): no GPU ran, skipped"; continue; }
    ran=1
    if ! cmp -s <(grep ' bits ' "$W/cpu.$C") <(grep ' bits ' "$W/all.$C"); then
        echo "FAIL gpu-call-cost ($C): the GPU's bits differ from the CPU's"; fail=1; continue
    fi
    bad=0
    for order in kord lanes; do
        us=$(awk -v o="$order" '$1 == o && $2 == "median_us" { print $3 }' "$W/all.$C")
        [ -n "$us" ] || { echo "FAIL gpu-call-cost ($C): no $order time"; bad=1; continue; }
        if [ "$us" -gt "$BOUND_US" ]; then
            echo "FAIL gpu-call-cost ($C): a one-row product in the $order order takes $us us a call on the GPU, over $BOUND_US"
            bad=1
        else
            echo "gpu-call-cost ($C): $order $us us a call (bound $BOUND_US)"
        fi
    done
    [ $bad = 0 ] || fail=1
done
[ $ran = 1 ] || { echo "--- gpu-call-cost: skipped (no GPU ran) ---"; exit 0; }
[ $fail = 0 ] && echo "--- gpu-call-cost: pass ---" || echo "--- gpu-call-cost: FAIL ---"
exit $fail
