#!/bin/bash
# defer-learn.sh — whether a block's GPU runs defer, learned per block
# (#1692): tests/par/defer/learn.xc on the GPU with XC_PAR_DEFER unset gives
# the CPU's answer, and auto times both ways for each of its two blocks and
# keeps one for each (which one is the machine's: not checked); with
# XC_PAR_DEFER=0 or 1 nothing is timed and the runs wait or defer as told.
# Run here on this machine's GPU, and, with XTC_LINUX_GPU_HOST, on that Linux
# host's CUDA and Vulkan devices (built here for x86-64 Linux with the
# runtime compiled in, copied there and run). Skipped without a GPU.
#
#   bash tests/par/defer-learn.sh
#   XTC_LINUX_GPU_HOST=<host> bash tests/par/defer-learn.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/defer/learn.xc
fail=0
# check <label> <dir>: cpu, learn.all, on.all, off.all and their .rc files in dir
check()
{
    local L=$1 D=$2
    [ "$(cat "$D/learn.rc")" = 0 ] || { echo "FAIL defer-learn ($L): the run exited $(cat "$D/learn.rc")"; fail=1; }
    grep -v '^par: ' "$D/learn.all" | cmp -s - "$D/cpu" || { echo "FAIL defer-learn ($L): the GPU differs from the CPU"; fail=1; }
    for b in lone ahead; do
        grep -q "defer_learn_$b: auto times .* runs next" "$D/learn.all" \
            || { echo "FAIL defer-learn ($L): $b: auto did not time the other way"; fail=1; }
        [ "$(grep -c "defer_learn_$b: auto keeps .* runs (the host waits" "$D/learn.all")" = 1 ] \
            || { echo "FAIL defer-learn ($L): $b: not one way kept"; fail=1; }
    done
    for m in on off; do
        grep -v '^par: ' "$D/$m.all" | cmp -s - "$D/cpu" || { echo "FAIL defer-learn ($L): XC_PAR_DEFER $m differs from the CPU"; fail=1; }
        grep -q 'auto times\|auto keeps .* runs (the host' "$D/$m.all" && { echo "FAIL defer-learn ($L): XC_PAR_DEFER $m still timed both ways"; fail=1; }
    done
    grep -q 'not waited for' "$D/on.all" || { echo "FAIL defer-learn ($L): XC_PAR_DEFER=1 did not defer"; fail=1; }
    grep -q 'not waited for' "$D/off.all" && { echo "FAIL defer-learn ($L): XC_PAR_DEFER=0 deferred"; fail=1; }
    grep -h "auto keeps .* runs (the host" "$D/learn.all" | sed 's/^par: /    /'
}
RUNS='XC_PAR=cpu timeout 600 ./f > cpu 2>&1
    for g in $GPUS; do mkdir -p $g; cp cpu $g/;
        env XC_PAR=gpu $GENV XC_PAR_REPORT=1 timeout 600 ./f > $g/learn.all 2>&1; echo $? > $g/learn.rc
        env XC_PAR=gpu $GENV XC_PAR_REPORT=1 XC_PAR_DEFER=1 timeout 600 ./f > $g/on.all 2>&1
        env XC_PAR=gpu $GENV XC_PAR_REPORT=1 XC_PAR_DEFER=0 timeout 600 ./f > $g/off.all 2>&1
    done'
LH=${XTC_LINUX_GPU_HOST:-}
if [ -n "$LH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    timeout 900 "$XC" -q --par-style=cpu --no-runtime-lib -A x86_64 -O2 -H . -o "$W/f" $F > "$W/b" 2>&1 \
        || { echo "FAIL defer-learn: learn.xc does not build for x86-64 Linux"; head -3 "$W/b"; exit 1; }
    RD=$(ssh $SSHO "$LH" 'mktemp -d /tmp/xc-dlearn.XXXXXX') || { echo "FAIL defer-learn: no scratch dir on $LH"; exit 1; }
    scp $SSHO -q "$W/f" "$LH:$RD/" || { echo "FAIL defer-learn: copy to $LH"; exit 1; }
    ssh $SSHO "$LH" "cd $RD && GPUS='cuda vulkan'; $(echo "$RUNS" | sed 's/\$GENV/XC_PAR_GPU=$g/')" \
        || { echo "FAIL defer-learn: the runs on $LH"; exit 1; }
    scp $SSHO -q -r "$LH:$RD/cuda" "$LH:$RD/vulkan" "$W/" || { echo "FAIL defer-learn: copy back from $LH"; exit 1; }
    ssh $SSHO "$LH" "rm -rf $RD"
    n=0
    for g in cuda vulkan; do
        grep -q 'items on the GPU' "$W/$g/learn.all" || { echo "    ($g: no device on $LH)"; continue; }
        check "$LH $g" "$W/$g"; n=$((n + 1))
    done
    [ $n -gt 0 ] || { echo "--- defer-learn: skipped (no GPU on $LH) ---"; exit 0; }
    [ $fail -eq 0 ] && echo "--- defer-learn: pass on $LH ($n interfaces) ---"
    exit $fail
fi
timeout 900 "$XC" -q -O2 -H . -o "$W/f" $F > "$W/b" 2>&1 \
    || { echo "FAIL defer-learn: learn.xc does not build"; head -3 "$W/b"; exit 1; }
(cd "$W" && GPUS=gpu GENV= && eval "$RUNS")
grep -q 'items on the GPU' "$W/gpu/learn.all" || { echo "--- defer-learn: skipped (no GPU ran) ---"; exit 0; }
check here "$W/gpu"
[ $fail -eq 0 ] && echo "--- defer-learn: pass ---"
exit $fail
