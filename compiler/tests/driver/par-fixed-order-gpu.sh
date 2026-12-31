#!/bin/bash
# par-fixed-order-gpu.sh — under :goal(accuracy) a GPU combines a float + or *
# reduction in the CPU's fixed order (#2118): each 256-item group of the range
# by the stride-halving tree, the groups' partials by the same tree, level by
# level. tests/driver/par-fixed-order-gpu/sums.xc runs on the CPU with 1 and 7
# threads, with XC_PAR=gpu and with XC_PAR=all (tiles across the devices):
# the bits must be the same. Where the GPU run
# did not take the GPU (none here, or it cannot run the block), the GPU leg is
# skipped and says so.
#
#   bash tests/driver/par-fixed-order-gpu.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -o "$W/sums" tests/driver/par-fixed-order-gpu/sums.xc > "$W/build" 2>&1 \
    || { echo "FAIL par-fixed-order-gpu: sums.xc does not build"; head -3 "$W/build"; exit 1; }
run() { perl -e 'alarm 300; exec @ARGV' env "$@" "$W/sums" 2>/dev/null; }
run XC_PAR=cpu XC_PAR_THREADS=1 > "$W/c1"
run XC_PAR=cpu XC_PAR_THREADS=7 > "$W/c7"
grep -v "ran on" "$W/c1" > "$W/c1.bits"; grep -v "ran on" "$W/c7" > "$W/c7.bits"
[ "$(wc -l < "$W/c1.bits")" -eq 8 ] || { echo "FAIL par-fixed-order-gpu: the CPU run printed $(wc -l < "$W/c1.bits") of 8 results"; fail=1; }
cmp -s "$W/c1.bits" "$W/c7.bits" || { echo "FAIL par-fixed-order-gpu: 1 and 7 CPU threads differ"; diff "$W/c1.bits" "$W/c7.bits"; fail=1; }
run XC_PAR=gpu > "$W/g"
# Where it ran: `cpu`, or a GPU as <api>:<device> (metal:…, cuda:…, vulkan:…).
if grep "ran on" "$W/g" | grep -qv "ran on cpu"; then
    grep -v "ran on" "$W/g" > "$W/g.bits"
    cmp -s "$W/c1.bits" "$W/g.bits" || { echo "FAIL par-fixed-order-gpu: the GPU's bits differ from the CPU's"; diff "$W/c1.bits" "$W/g.bits"; fail=1; }
else
    echo "par-fixed-order-gpu: the GPU leg skipped (the block did not run on a GPU here)"
fi
# Every device at once (XC_PAR=all): a run cut into tiles over the GPU and
# the CPU takes the same order, tile by tile (#2118 part 3).
run XC_PAR=all > "$W/a"
grep -v "ran on" "$W/a" > "$W/a.bits"
cmp -s "$W/c1.bits" "$W/a.bits" || { echo "FAIL par-fixed-order-gpu: XC_PAR=all (tiles) differs from the CPU"; diff "$W/c1.bits" "$W/a.bits"; fail=1; }
[ $fail = 0 ] && echo "par-fixed-order-gpu: ok ($(grep "ran on" "$W/g" | head -1 | sed 's/^sums //'))"
exit $fail
