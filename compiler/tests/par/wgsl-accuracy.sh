#!/bin/bash
# wgsl-accuracy.sh — a :goal(accuracy) block's WebGPU kernel rounds each float
# product on its own (#810). WGSL lets a shader compiler contract a*b + c
# into an FMA, and a browser's compiler reassociates float operations too, so
# under accuracy every f32 product goes through an integer OR with xc_zero, a
# 0 only the dispatch knows; every sum and difference too, since Metal's fast
# math regrouped a reduction's running sum (#967).
# tests/fixtures/par_accuracy_mul_sub.xc built for
# wasm32: its WGSL declares and sets xc_zero and passes the product through
# it. The same block with :goal(speed) has none of it. Both compilers write
# the same WGSL. The fixture's answer on a WebGPU device is checked by the
# browser leg, as every par fixture's.
#
#   bash tests/par/wgsl-accuracy.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/fixtures/par_accuracy_mul_sub.xc
sed 's/:goal(accuracy)/:goal(speed)/' "$F" > "$W/speed.xc"
fail=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    for v in acc speed; do
        src=$F; [ $v = speed ] && src=$W/speed.xc
        "$XC" -q -O2 -H . -A wasm32 -o "$W/$v.$C.wasm" "$src" > "$W/b" 2>&1 || { echo "FAIL wgsl-accuracy ($C, $v): no build: $(head -c 300 "$W/b")"; fail=1; continue 2; }
        strings -n 3 "$W/$v.$C.wasm" | sed -n '/^@group/,$p' > "$W/$v.$C.wgsl"
    done
    grep -q '^var<private> xc_zero: u32;$' "$W/acc.$C.wgsl" || { echo "FAIL wgsl-accuracy ($C): no xc_zero declared"; fail=1; }
    grep -q 'xc_zero = 1u - min(span\[2\].x | span\[2\].y, 1u);' "$W/acc.$C.wgsl" || { echo "FAIL wgsl-accuracy ($C): xc_zero is not set"; fail=1; }
    grep -qE 'bitcast<f32>\(bitcast<u32>\([a-z0-9_]+ \* [a-z0-9_]+\) \| xc_zero\)' "$W/acc.$C.wgsl" || { echo "FAIL wgsl-accuracy ($C): a product does not go through xc_zero"; fail=1; }
    grep -qE 'bitcast<f32>\(bitcast<u32>\([a-z0-9_]+ - [a-z0-9_]+\) \| xc_zero\)' "$W/acc.$C.wgsl" || { echo "FAIL wgsl-accuracy ($C): a difference does not go through xc_zero (#967)"; fail=1; }
    if grep -qE '[(][a-z0-9_]+ \* [a-z0-9_]+[)] - ' "$W/acc.$C.wgsl"; then
        echo "FAIL wgsl-accuracy ($C): a product feeds a subtraction directly:"; grep -E '[(][a-z0-9_]+ \* [a-z0-9_]+[)] - ' "$W/acc.$C.wgsl" | head -2; fail=1
    fi
    grep -q 'xc_zero' "$W/speed.$C.wgsl" && { echo "FAIL wgsl-accuracy ($C): a speed block uses xc_zero"; fail=1; }
done
if [ -f "$W/acc.xcc-xc.wgsl" ] && [ -f "$W/acc.xcc.wgsl" ]; then
    cmp -s "$W/acc.xcc-xc.wgsl" "$W/acc.xcc.wgsl" || { echo "FAIL wgsl-accuracy: the two builds' WGSL differ"; fail=1; }
fi
[ $fail = 0 ] && echo "--- wgsl-accuracy: ok ---"
exit $fail
