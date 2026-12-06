#!/bin/bash
# ct-select-branch.sh — in a `:constantTime` function a ternary on values is a
# select, never a branch (#1040, rule 1). A ternary whose arms are pure is
# lowered as a Select at every level, and select-branch (which on arm64 turns
# a float select on one bit of a value, in a loop, back into a branch around
# its arm, #22) leaves it alone; arm64 emits it as fcsel, at -O0 and -O2. The
# plain copy is the control: at -O2 it must have lost its fcsel, or the test
# proves nothing. Both compilers; both copies must give the same sums.
#
#   bash tests/driver/ct-select-branch.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/sb.xc" <<'XC'
#import "Stdio.xc"
f32 gradPlain(u32* h, f32* u, u32 n)
{
    f32 s = 0.0;
    for (u32 i in 0..n)
    {
        f32 v = u[i];
        s = s + ((h[i] & (u32)2) != (u32)0 ? 0.0 - v * 3.0 : v);
    }
    return s;
}
f32 gradCt(u32* h, f32* u, u32 n) : constantTime
{
    f32 s = 0.0;
    for (u32 i in 0..n)
    {
        f32 v = u[i];
        u32 bit = h[i] & (u32)2;
        s = s + (bit != (u32)0 ? 0.0 - v * 3.0 : v);
    }
    return s;
}
i32 main(void)
{
    u32 h[64];
    f32 u[64];
    for (u32 i in 0..64) { h[i] = i * (u32)2654435761; u[i] = (f32)(i % 7) * 0.5; }
    Stdio.printf("%d %d\n", (i32)gradPlain(h, u, (u32)64), (i32)gradCt(h, u, (u32)64));
    return 0;
}
XC
body() { awk -v f="_$2:" '$0 == f {p = 1; next} p && /^_[A-Za-z0-9_$]+:$/ {exit} p' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    for o in 0 2; do
        "$XC" -q -O$o -A arm64 -H . -S -o "$W/$C$o.s" "$W/sb.xc" > "$W/$C.err" 2>&1 \
            || { echo "FAIL ct-select-branch ($C -O$o): does not build: $(head -c 200 "$W/$C.err")"; fail=1; continue; }
        body "$W/$C$o.s" gradCt | grep -q "fcsel" || { echo "FAIL ct-select-branch ($C -O$o): the :constantTime ternary is a branch, not an fcsel"; fail=1; }
    done
    body "$W/${C}2.s" gradPlain | grep -q "fcsel" && { echo "FAIL ct-select-branch ($C): the control kept its fcsel at -O2 (select-branch did not fire), so the test proves nothing"; fail=1; }
    if [ "$(uname -m)" = arm64 ]; then
        "$XC" -q -O2 -H . -o "$W/$C.bin" "$W/sb.xc" > /dev/null 2>&1
        got=$("$W/$C.bin"); set -- $got
        [ -n "${1:-}" ] && [ "${1:-}" = "${2:-}" ] || { echo "FAIL ct-select-branch ($C): the two copies give '$got'"; fail=1; }
    fi
done
[ "$fail" = 0 ] && echo "ct-select-branch: ok"
exit $fail
