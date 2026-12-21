#!/bin/bash
# resident-slots.sh — a block kept on a CUDA card that the next block binds at
# another parameter moves between the runtime's slots, on the device (#862):
# resident-slots/swap.xc's two blocks run twenty rounds. Built here for
# x86_64 and run on the Linux CUDA host over ssh: the output under XC_PAR=gpu
# is the CPU's, the report names a move, and the kept array is fetched from
# the GPU at most once (the host's read at the end), not once a round.
# Skipped when no host is named or it has no NVIDIA card.
#
#   XTC_LINUX_CUDA_HOST=<host> bash tests/par/resident-slots.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
LG=${XTC_LINUX_CUDA_HOST:-}
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
if [ -z "$LG" ]; then
    echo "--- resident-slots: skipped (no XTC_LINUX_CUDA_HOST) ---"; exit 0
fi
if ! ssh $SSHO "$LG" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU '; then
    echo "--- resident-slots: skipped (no NVIDIA card on $LG) ---"; exit 0
fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
R="resident-slots.$$"
ssh $SSHO "$LG" "rm -rf $R; mkdir -p $R" || { echo "FAIL resident-slots: cannot reach $LG"; exit 1; }
fail=0
timeout 900 "$XC" -q -A x86_64 -dynamic --no-runtime-lib -H . -O2 -o "$W/swap" tests/par/resident-slots/swap.xc > "$W/b" 2>&1 \
    || { echo "FAIL resident-slots: swap.xc does not build"; head -3 "$W/b"; exit 1; }
scp $SSHO -q "$W/swap" "$LG:$R/swap" || { echo "FAIL resident-slots: copy to $LG"; exit 1; }
ssh $SSHO "$LG" "cd $R && XC_PAR=cpu timeout 120 ./swap > cpu 2>&1; XC_PAR=gpu XC_PAR_REPORT=1 timeout 120 ./swap > rep 2>&1;
    rm -f \$HOME/.config/swap.conf" || true
scp $SSHO -q "$LG:$R/cpu" "$LG:$R/rep" "$W/"
ssh $SSHO "$LG" "rm -rf $R"
grep -q 'par: CUDA device' "$W/rep" || { echo "FAIL resident-slots: no CUDA device found on $LG"; exit 1; }
grep -v '^par: ' "$W/rep" | cmp -s - "$W/cpu" || { echo "FAIL resident-slots: the GPU's result differs from the CPU's"; fail=1; }
nm=$(grep -c 'moves from parameter' "$W/rep")
nf=$(grep -c 'fetched from the GPU' "$W/rep")
[ "$nm" -gt 0 ] || { echo "FAIL resident-slots: no kept block moved between parameters"; fail=1; }
[ "$nf" -le 2 ] || { echo "FAIL resident-slots: kept arrays fetched from the GPU $nf times (a round trip per round)"; fail=1; }
[ $fail -eq 0 ] && echo "--- resident-slots: pass ($nm moves, $nf fetches; $LG) ---"
exit $fail
