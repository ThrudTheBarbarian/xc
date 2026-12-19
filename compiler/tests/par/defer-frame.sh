#!/bin/bash
# defer-frame.sh — what a deferred GPU run's frame copies in (#1692):
# tests/par/defer/frame.xc run deferred on the GPU (XC_PAR_DEFER=1) must give
# the CPU's answers: a block that writes only some elements keeps the rest, a
# block that writes all of an array shorter than its block keeps the block's
# tail, and an input changed between deferred runs (here and from another
# thread) is seen by each run as it was. Run here on this machine's GPU, and,
# with XTC_LINUX_GPU_HOST, on that Linux host's Vulkan device (built here for
# x86-64 Linux with the runtime compiled in, copied there and run), where the
# deferred frame copies its arrays. Skipped without a GPU.
#
#   bash tests/par/defer-frame.sh
#   XTC_LINUX_GPU_HOST=<host> bash tests/par/defer-frame.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/defer/frame.xc
fail=0
LH=${XTC_LINUX_GPU_HOST:-}
if [ -n "$LH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    timeout 900 "$XC" -q --par-style=cpu --no-runtime-lib -A x86_64 -O2 -H . -o "$W/f" $F > "$W/b" 2>&1 \
        || { echo "FAIL defer-frame: frame.xc does not build for x86-64 Linux"; head -3 "$W/b"; exit 1; }
    RD=$(ssh $SSHO "$LH" 'mktemp -d /tmp/xc-dframe.XXXXXX') || { echo "FAIL defer-frame: no scratch dir on $LH"; exit 1; }
    scp $SSHO -q "$W/f" "$LH:$RD/" || { echo "FAIL defer-frame: copy to $LH"; exit 1; }
    ssh $SSHO "$LH" "cd $RD && XC_PAR=cpu timeout 600 ./f > cpu 2>&1;
        XC_PAR=gpu XC_PAR_GPU=vulkan XC_PAR_DEFER=1 XC_PAR_REPORT=1 timeout 600 ./f > vk.all 2>&1; echo \$? > vk.rc" \
        || { echo "FAIL defer-frame: the run on $LH"; exit 1; }
    scp $SSHO -q "$LH:$RD/*" "$W/" || { echo "FAIL defer-frame: copy back from $LH"; exit 1; }
    ssh $SSHO "$LH" "rm -rf $RD"
    grep -q 'Vulkan device is' "$W/vk.all" || { echo "--- defer-frame: skipped (no Vulkan device on $LH) ---"; exit 0; }
    [ "$(cat "$W/vk.rc")" = 0 ] || { echo "FAIL defer-frame ($LH): the Vulkan run exited $(cat "$W/vk.rc")"; fail=1; }
    grep -v '^par: ' "$W/vk.all" > "$W/vk"
    cmp -s "$W/vk" "$W/cpu" || { echo "FAIL defer-frame ($LH): Vulkan, deferred, differs from the CPU"; diff "$W/cpu" "$W/vk" | head -8; fail=1; }
    nd=$(grep -c 'not waited for' "$W/vk.all")
    [ "$nd" -gt 0 ] || { echo "FAIL defer-frame ($LH): no Vulkan run was deferred"; fail=1; }
    [ $fail -eq 0 ] && echo "--- defer-frame: pass on $LH's Vulkan ($nd runs deferred) ---"
    exit $fail
fi
timeout 900 "$XC" -q -O2 -H . -o "$W/f" $F > "$W/b" 2>&1 \
    || { echo "FAIL defer-frame: frame.xc does not build"; head -3 "$W/b"; exit 1; }
XC_PAR=cpu timeout 600 "$W/f" > "$W/cpu" 2>&1
XC_PAR=gpu XC_PAR_DEFER=1 XC_PAR_REPORT=1 timeout 600 "$W/f" > "$W/gpu.all" 2>&1; rc=$?
grep -q 'items on the GPU' "$W/gpu.all" || { echo "--- defer-frame: skipped (no GPU ran) ---"; exit 0; }
[ $rc -eq 0 ] || { echo "FAIL defer-frame: the GPU run exited $rc"; fail=1; }
grep -v '^par: ' "$W/gpu.all" > "$W/gpu"
cmp -s "$W/gpu" "$W/cpu" || { echo "FAIL defer-frame: the GPU, deferred, differs from the CPU"; diff "$W/cpu" "$W/gpu" | head -8; fail=1; }
nd=$(grep -c 'not waited for' "$W/gpu.all")
[ $fail -eq 0 ] && echo "--- defer-frame: pass ($nd runs deferred) ---"
exit $fail
