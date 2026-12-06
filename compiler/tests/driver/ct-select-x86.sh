#!/bin/bash
# ct-select-x86.sh — a float select in a `:constantTime` function is
# branchless on x86-64 (#1040, rule 1). There is no cmov for xmm, so a plain
# float select is a branch around a move (and may compute an arm only when
# taken, or share one branch with a second select); in a `:constantTime`
# function both values go through general registers and a cmov. The plain
# copy is the control: it must still branch, or the test proves nothing.
# Both compilers, f32 and f64, a fused compare and a bool condition; on an
# x86-64 host the program's answers are checked too.
#
#   bash tests/driver/ct-select-x86.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/fs.xc" <<'XC'
#import "Stdio.xc"
f32 selPlain(f32 a, f32 b, u32 k)
{
    return k > (u32)3 ? a * 2.0 : b;
}
f32 selCt(f32 a, f32 b, u32 k) : constantTime
{
    return k > (u32)3 ? a * 2.0 : b;
}
f64 selCt64(f64 a, f64 b, bool c) : constantTime
{
    f64 x = a - b;
    return c ? x : b + 1.0;
}
i32 main(void)
{
    i32 s = 0;
    for (u32 k in 0..8)
        s = s * 3 + (i32)selPlain((f32)k, 0.5, k) + (i32)selCt((f32)k, 0.5, k) + (i32)selCt64((f64)k, 2.0, (k & (u32)1) == (u32)1);
    Stdio.printf("%d\n", s);
    return 0;
}
XC
body() { awk -v f="$2:" '$0 == f {p = 1; next} p && /^[A-Za-z_][A-Za-z0-9_$]*:$/ {exit} p' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -A x86_64 -H . -S -o "$W/$C.s" "$W/fs.xc" > "$W/$C.err" 2>&1 \
        || { echo "FAIL ct-select-x86 ($C): does not build: $(head -c 200 "$W/$C.err")"; fail=1; continue; }
    # A plain float select branches to a `.L_fsel_` label, which nothing else
    # uses. selPlain is inlined into main, so main must carry one.
    body "$W/$C.s" main | grep -q "\.L_fsel_" || { echo "FAIL ct-select-x86 ($C): the control (selPlain, inlined into main) has no float-select branch, so the test proves nothing"; fail=1; }
    for f in selCt selCt64; do
        b=$(body "$W/$C.s" $f)
        [ -n "$b" ] || { echo "FAIL ct-select-x86 ($C): no body for $f"; fail=1; continue; }
        echo "$b" | grep -Eq "^[[:space:]]*j[a-z]+[[:space:]]+\.L" && { echo "FAIL ct-select-x86 ($C): $f branches"; fail=1; }
        echo "$b" | grep -q "\.L_fsel_" && { echo "FAIL ct-select-x86 ($C): $f has a float-select branch"; fail=1; }
        echo "$b" | grep -q "cmov" || { echo "FAIL ct-select-x86 ($C): $f has no cmov"; fail=1; }
    done
    if [ "$(uname -m)" = x86_64 ]; then
        "$XC" -q -O2 -H . -o "$W/$C.bin" "$W/fs.xc" > /dev/null 2>&1
        got=$("$W/$C.bin")
        [ "$got" = "7476" ] || { echo "FAIL ct-select-x86 ($C): printed '$got', want '7476'"; fail=1; }
    fi
done
[ "$fail" = 0 ] && echo "ct-select-x86: ok"
exit $fail
