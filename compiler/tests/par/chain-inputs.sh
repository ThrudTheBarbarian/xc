#!/bin/bash
# chain-inputs.sh — a chain's inputs stay on the GPU as clean copies (#862):
# chain-inputs/inputs.xc's `a`, read by the chain and never written by it, is
# read by the host after every round and written by it before every other.
# Built here for x86_64 and run on the Linux CUDA host over ssh, on CUDA and
# on Vulkan: the output is the CPU's (so a host write reaches the next
# round), and no report line says a's bytes were fetched from the GPU (so a
# host read of it costs nothing). Skipped when no host is named or it has no
# NVIDIA card.
#
#   XTC_LINUX_CUDA_HOST=<host> bash tests/par/chain-inputs.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
LG=${XTC_LINUX_CUDA_HOST:-}
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
if [ -z "$LG" ]; then
    echo "--- chain-inputs: skipped (no XTC_LINUX_CUDA_HOST) ---"; exit 0
fi
if ! ssh $SSHO "$LG" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU '; then
    echo "--- chain-inputs: skipped (no NVIDIA card on $LG) ---"; exit 0
fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
R="chain-inputs.$$"
ABYTES=$(( (1048576 + 1024) * 4 ))
ssh $SSHO "$LG" "rm -rf $R; mkdir -p $R" || { echo "FAIL chain-inputs: cannot reach $LG"; exit 1; }
fail=0
timeout 900 "$XC" -q -A x86_64 -dynamic --no-runtime-lib -H . -O2 -o "$W/inputs" tests/par/chain-inputs/inputs.xc > "$W/b" 2>&1 \
    || { echo "FAIL chain-inputs: inputs.xc does not build"; head -3 "$W/b"; exit 1; }
scp $SSHO -q "$W/inputs" "$LG:$R/inputs" || { echo "FAIL chain-inputs: copy to $LG"; exit 1; }
ssh $SSHO "$LG" "cd $R && XC_PAR=cpu timeout 120 ./inputs > cpu 2>&1;
    XC_PAR=gpu XC_PAR_REPORT=1 timeout 120 ./inputs > cuda 2>&1; rm -f \$HOME/.config/inputs.conf;
    XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_REPORT=1 timeout 120 ./inputs > vulkan 2>&1; rm -f \$HOME/.config/inputs.conf" || true
scp $SSHO -q "$LG:$R/cpu" "$LG:$R/cuda" "$LG:$R/vulkan" "$W/"
ssh $SSHO "$LG" "rm -rf $R"
for dev in cuda vulkan; do
    grep -q 'items on the GPU' "$W/$dev" || { echo "FAIL chain-inputs ($dev): nothing ran on the GPU"; fail=1; continue; }
    grep -v '^par: ' "$W/$dev" | cmp -s - "$W/cpu" || { echo "FAIL chain-inputs ($dev): the GPU's output differs from the CPU's"; grep -v '^par: ' "$W/$dev" | diff - "$W/cpu" | head -4; fail=1; }
    nf=$(grep -c "par: $ABYTES bytes fetched from the GPU" "$W/$dev")
    [ "$nf" = 0 ] || { echo "FAIL chain-inputs ($dev): the input was fetched from the GPU $nf times"; fail=1; }
done
[ $fail -eq 0 ] && echo "--- chain-inputs: pass ($LG) ---"
exit $fail
