#!/bin/bash
# defer.sh — GPU blocks committed without the host waiting (#1322):
# tests/fixtures/par_defer.xc under XC_PAR=gpu gives its expected answers and
# reports runs not waited for; with XC_PAR_DEFER=0 the same answers and none;
# a deferred write is seen by the next block however much of the array each
# reads; and a GPU block that divides by zero, followed by printing, still ends the
# program with status 70 and a message naming the block's line. Skipped
# without a GPU.
#
#   bash tests/par/defer.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
timeout 900 "$XC" -q -O2 -H . -o "$W/d" tests/fixtures/par_defer.xc > "$W/b" 2>&1 \
    || { echo "FAIL defer: par_defer.xc does not build"; head -3 "$W/b"; exit 1; }
XC_PAR=gpu XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/gpu.all" 2>&1; rc=$?
grep -v '^par: ' "$W/gpu.all" > "$W/gpu"
if ! grep -q 'items on the GPU' "$W/gpu.all"; then
    echo "--- defer: skipped (no GPU ran) ---"; exit 0
fi
[ $rc -eq 0 ] || { echo "FAIL defer: the GPU run exited $rc"; fail=1; }
cmp -s "$W/gpu" tests/fixtures/par_defer.expected.out \
    || { echo "FAIL defer: wrong answers under XC_PAR=gpu"; diff tests/fixtures/par_defer.expected.out "$W/gpu" | head -8; fail=1; }
nd=$(grep -c 'not waited for' "$W/gpu.all")
if [ "$PLAT" = osx ]; then
    [ "$nd" -gt 0 ] || { echo "FAIL defer: no run was committed without waiting on Metal"; fail=1; }
fi
XC_PAR=gpu XC_PAR_DEFER=0 XC_PAR_REPORT=1 timeout 600 "$W/d" > "$W/off.all" 2>&1
grep -v '^par: ' "$W/off.all" > "$W/off"
cmp -s "$W/off" tests/fixtures/par_defer.expected.out || { echo "FAIL defer: wrong answers with XC_PAR_DEFER=0"; fail=1; }
grep -q 'not waited for' "$W/off.all" && { echo "FAIL defer: XC_PAR_DEFER=0 still deferred"; fail=1; }
# A block reading half an array, a deferred block writing all of it, then a
# block reading the half again: the last must see the write. The runs were
# not ordered when the GPU saw the array through buffers of two lengths; the
# failure came and went, so the program runs eight times.
timeout 900 "$XC" -q -O2 -H . -o "$W/a" tests/par/defer/alias.xc > "$W/ab" 2>&1 \
    || { echo "FAIL defer: alias.xc does not build"; head -3 "$W/ab"; exit 1; }
XC_PAR=cpu timeout 600 "$W/a" > "$W/a.ref" 2>&1
abad=0
for r in 1 2 3 4 5 6 7 8; do
    XC_PAR=gpu timeout 600 "$W/a" > "$W/a.out" 2>&1
    cmp -s "$W/a.out" "$W/a.ref" || abad=$((abad + 1))
done
[ $abad -eq 0 ] || { echo "FAIL defer: alias.xc differs from the CPU in $abad of 8 GPU runs"; fail=1; }
timeout 900 "$XC" -q -O2 -H . -o "$W/z" tests/par/defer/divzero.xc > "$W/zb" 2>&1 \
    || { echo "FAIL defer: divzero.xc does not build"; head -3 "$W/zb"; exit 1; }
XC_PAR=gpu timeout 600 "$W/z" > "$W/z.out" 2> "$W/z.err"; zrc=$?
[ $zrc -eq 70 ] || { echo "FAIL defer: a GPU divide by zero exited $zrc, not 70"; fail=1; }
grep -q 'divzero.xc:18' "$W/z.err" || { echo "FAIL defer: the divide-by-zero message does not name the block's line"; head -3 "$W/z.err"; fail=1; }
[ $fail -eq 0 ] && echo "--- defer: pass ($nd runs not waited for) ---"
exit $fail
