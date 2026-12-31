#!/bin/bash
# mathdet-no-fma.sh — the deterministic maths routines (xcFdet* in
# MathDet.xc) never inline, so a :goal(speed) loop cannot mark their adds
# `contract` and fuse a multiply-add on arm64 (#2163). A single-block
# xcFdet* function called from a speed loop stays a call and keeps its own
# rounded multiply and add, while the same function under any other name
# inlines and fuses. Read from arm64 -S; --par-style=cpu keeps the loop a
# loop.
#
#   bash tests/driver/mathdet-no-fma.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/t.xc" <<'SRC'
#import "Stdio.xc"
float xcFdetMulAdd(float a, float b, float c) { return a * b + c; }
float plainMulAdd(float a, float b, float c) { return a * b + c; }
float a[64];
float b[64];
float c[64];
float acc(u32 base)
{
    float s = 0.0f;
    for (u32 k = (u32)0; k < (u32)4; k++) :goal(speed)
        {
        s = s + xcFdetMulAdd(a[base + k], b[base + k], c[base + k]);
        s = s + plainMulAdd(a[base + k], b[base + k], c[base + k]);
        }
    return s;
}
i32 main(void)
{
    for (u32 i in 0..64) { a[i] = (float)i * 0.5f; b[i] = 1.5f; c[i] = 0.25f; }
    Stdio.printf("%d\n", (i32)acc((u32)8));
    return 0;
}
SRC
"$XC" -q -A arm64 -H . -O2 --par-style=cpu -S -o "$W/t.s" "$W/t.xc" > "$W/t.err" 2>&1 \
    || { echo "FAIL mathdet-no-fma: does not build"; head -3 "$W/t.err"; exit 1; }
fail=0
# A function's body only: from its label to the next global one.
fnbody() { awk -v sym="_$1:" '$0==sym{p=1;next} p&&/^_[A-Za-z0-9_$]*:$/{exit} p' "$W/t.s"; }
fnbody xcFdetMulAdd > "$W/fma.fn"
fnbody acc > "$W/acc.fn"
# The xcFdet* routine stays a real function with its own rounded operations.
[ -s "$W/fma.fn" ] || { echo "FAIL mathdet-no-fma: xcFdetMulAdd was not emitted (inlined and dropped)"; fail=1; }
if grep -qE '^[[:space:]]+(fmadd|fmla)' "$W/fma.fn"; then
    echo "FAIL mathdet-no-fma: the xcFdet* routine fused"; fail=1
fi
grep -qE '^[[:space:]]+fmul' "$W/fma.fn" || { echo "FAIL mathdet-no-fma: xcFdetMulAdd does not multiply"; fail=1; }
grep -qE '^[[:space:]]+fadd' "$W/fma.fn" || { echo "FAIL mathdet-no-fma: xcFdetMulAdd does not add"; fail=1; }
# ...and the speed loop calls it rather than carrying its fused body.
grep -qE '^[[:space:]]+bl[[:space:]]+_xcFdetMulAdd$' "$W/acc.fn" \
    || { echo "FAIL mathdet-no-fma: the speed loop does not call xcFdetMulAdd"; fail=1; }
# The same function under another name inlines into the speed loop, where
# the unrolled body fuses: that is what the xcFdet* name is kept out of.
[ "$(grep -cE '^[[:space:]]+(fmadd|fmla)' "$W/acc.fn")" -ge 3 ] \
    || { echo "FAIL mathdet-no-fma: the plain helper did not fuse in the speed loop"; fail=1; }
[ $fail = 0 ] && echo "--- mathdet-no-fma: pass ---" || { echo "--- mathdet-no-fma: FAIL ---"; exit 1; }
