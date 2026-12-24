#!/bin/bash
# tiles-auto.sh — CUDA runs a block in one shot or cut into tiles, whichever
# auto measured faster for it (#1895). tests/par/tiles-auto/step.xc runs a
# block over 16M floats 30 times, its arrays not kept on the card. On the
# CUDA host: the output must be the CPU's; XC_PAR_REPORT must say which way
# auto kept, and every run after must go that way; and with XC_PAR_TILES=0 no
# run is tiled. Which way wins is the machine's.
#
#   XTC_LINUX_CUDA_HOST=<host> bash tests/par/tiles-auto.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
LG=${XTC_LINUX_CUDA_HOST:-}
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
if [ -z "$LG" ]; then
    echo "--- tiles-auto: skipped (no XTC_LINUX_CUDA_HOST) ---"; exit 0
fi
if ! ssh $SSHO "$LG" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU '; then
    echo "--- tiles-auto: skipped (no NVIDIA card on $LG) ---"; exit 0
fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
R="tiles-auto.$$"
ssh $SSHO "$LG" "rm -rf $R; mkdir -p $R" || { echo "FAIL tiles-auto: cannot reach $LG"; exit 1; }
fail=0
perl -e 'alarm 900; exec @ARGV' "$XC" -q -A x86_64 -dynamic --no-runtime-lib -H . -O2 -o "$W/step" tests/par/tiles-auto/step.xc > "$W/b" 2>&1 \
    || { echo "FAIL tiles-auto: step.xc does not build"; head -3 "$W/b"; exit 1; }
scp $SSHO -q "$W/step" "$LG:$R/step" || { echo "FAIL tiles-auto: copy to $LG"; exit 1; }
ssh $SSHO "$LG" "cd $R && export XC_PAR_RESIDENT=0 XCC_SETTINGS_DIR=\$PWD/s; XC_PAR=cpu timeout 300 ./step > cpu 2>&1;
    XC_PAR=gpu XC_PAR_GPU=cuda XC_PAR_REPORT=1 timeout 300 ./step > auto 2>&1; rm -rf s;
    XC_PAR=gpu XC_PAR_GPU=cuda XC_PAR_TILES=0 XC_PAR_REPORT=1 timeout 300 ./step > whole 2>&1" || true
scp $SSHO -q "$LG:$R/cpu" "$LG:$R/auto" "$LG:$R/whole" "$W/"
ssh $SSHO "$LG" "rm -rf $R"
grep -q 'items on the GPU' "$W/auto" || { echo "FAIL tiles-auto: nothing ran on the GPU"; exit 1; }
for m in auto whole; do
    grep -v '^par: ' "$W/$m" | cmp -s - "$W/cpu" || { echo "FAIL tiles-auto ($m): output differs from the CPU's"; fail=1; }
done
kept=$(grep -o 'auto keeps [a-z ]*(' "$W/auto" | sed 's/auto keeps //; s/ ($//')
case "$kept" in
    tiles)      ! sed -n '/auto keeps/,$p' "$W/auto" | grep 'step: [0-9]* items' | grep -qv 'in [0-9]* tiles' \
                    || { echo "FAIL tiles-auto: a run in one shot after tiles were kept"; fail=1; } ;;
    "one shot") ! sed -n '/auto keeps/,$p' "$W/auto" | grep 'step: [0-9]* items' | grep -q 'in [0-9]* tiles' \
                    || { echo "FAIL tiles-auto: a run in tiles after one shot was kept"; fail=1; } ;;
    *)          echo "FAIL tiles-auto: auto said nothing of its choice"; grep 'step:' "$W/auto" | head -5; fail=1 ;;
esac
grep -q 'in [0-9]* tiles' "$W/whole" && { echo "FAIL tiles-auto: a tiled run under XC_PAR_TILES=0"; fail=1; }
[ $fail -eq 0 ] && echo "--- tiles-auto: pass ($LG; kept $kept: $(grep -o '(a run [^)]*)' "$W/auto")) ---"
exit $fail
