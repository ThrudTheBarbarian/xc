#!/bin/bash
# evict.sh — kept arrays given back when a discrete GPU runs short of memory
# (#1800): tests/par/evict/evict.xc, built for x86-64 Linux with the runtime
# compiled in and run on XTC_LINUX_CUDA_HOST through CUDA and Vulkan, with
# residency on (XC_PAR_RESIDENT=1). With XC_PAR_DEVICE_CAP=18874368 the
# second block's buffer does not fit beside the kept arrays it does not bind,
# so one is copied back ("copied back to make room"); without the cap
# nothing is. Each run's answers must be the CPU's.
#
#   XTC_LINUX_CUDA_HOST=<host> bash tests/par/evict.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
H=${XTC_LINUX_CUDA_HOST:-}
[ -n "$H" ] || { echo "--- evict: skipped (no XTC_LINUX_CUDA_HOST) ---"; exit 0; }
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
"$XC" -q -O2 --par-style=cpu --no-runtime-lib -A x86_64 -H . -o "$W/evict" tests/par/evict/evict.xc > "$W/b" 2>&1 \
    || { echo "FAIL evict: does not build"; head -3 "$W/b"; exit 1; }
RD=$(ssh $SSHO "$H" 'mktemp -d /tmp/xc-evict.XXXXXX') || { echo "FAIL evict: no scratch dir on $H"; exit 1; }
scp $SSHO -q "$W/evict" "$H:$RD/" || exit 1
ssh $SSHO "$H" "cd $RD && XC_PAR=cpu ./evict > cpu 2>&1;
  for api in cuda vulkan; do
    XC_PAR=gpu XC_PAR_GPU=\$api XC_PAR_RESIDENT=1 XC_PAR_REPORT=1 XC_PAR_DEVICE_CAP=18874368 timeout 300 ./evict > capped.\$api 2>&1
    XC_PAR=gpu XC_PAR_GPU=\$api XC_PAR_RESIDENT=1 XC_PAR_REPORT=1 timeout 300 ./evict > free.\$api 2>&1
  done" || { echo "FAIL evict: the runs on $H"; exit 1; }
scp $SSHO -q "$H:$RD/*" "$W/" && ssh $SSHO "$H" "rm -rf $RD"
fail=0
for api in cuda vulkan; do
    grep -q "items on the GPU" "$W/capped.$api" || { echo "    ($api: no device)"; continue; }
    for m in capped free; do
        grep -v '^par: ' "$W/$m.$api" | cmp -s - "$W/cpu" || { echo "FAIL evict ($api, $m): differs from the CPU"; grep -v '^par: ' "$W/$m.$api" | head -2; fail=1; }
        grep -q 'kept on the GPU$\|bytes kept on the GPU' "$W/$m.$api" || { echo "FAIL evict ($api, $m): nothing was kept on the GPU"; fail=1; }
    done
    n=$(grep -c 'copied back to make room' "$W/capped.$api")
    [ "$n" -gt 0 ] || { echo "FAIL evict ($api): under the cap nothing was given back"; fail=1; }
    grep -q 'copied back to make room' "$W/free.$api" && { echo "FAIL evict ($api): something was given back with no cap"; fail=1; }
    echo "    $api: $n given back under the cap"
done
[ $fail = 0 ] && echo "--- evict: pass ---"
exit $fail
