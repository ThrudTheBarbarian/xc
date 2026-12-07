#!/bin/bash
# ct-div-warn.sh — a divide or remainder by a value in a `:constantTime`
# function is warned (#1040, rule 4): its time depends on the operands on most
# CPUs. Integer `/` and `%` and float `/` by a variable warn, on their own
# lines; by a literal (under casts) they do not, nor anything in a plain
# function; -Wno-ct-division silences it. Both compilers.
#
#   bash tests/driver/ct-div-warn.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/dv.xc" <<'XC'
#import "Stdio.xc"
u32 plain(u32 a, u32 b)
{
    return a / b + a % b;
}
u32 mixed(u32 a, u32 b, f32 x, f32 y) : constantTime
{
    u32 q = a / b;
    u32 r = a % (u32)7;
    f32 z = x / y;
    f32 h = x / 2.0;
    q /= (u32)3;
    return q + r + (u32)z + (u32)h + a % b;
}
i32 main(void)
{
    Stdio.printf("%u %u\n", plain((u32)17, (u32)5), mixed((u32)17, (u32)5, 9.0, 2.0));
    return 0;
}
XC
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -O2 -H . -o "$W/$C" "$W/dv.xc" > "$W/$C.err" 2>&1 || { echo "FAIL ct-div-warn ($C): does not build: $(head -c 200 "$W/$C.err")"; fail=1; continue; }
    lines=$(sed -E 's/\x1b\[[0-9;]*m//g' "$W/$C.err" | grep "data-dependent time" | sed -E 's/.*dv\.xc:([0-9]+):.*/\1/' | sort -n | tr '\n' ' ')
    [ "$lines" = "8 10 13 " ] || { echo "FAIL ct-div-warn ($C): warned on lines '$lines', want '8 10 13 '"; sed -E 's/\x1b\[[0-9;]*m//g' "$W/$C.err" | grep -i warn | head -6 | sed 's/^/    /'; fail=1; }
    "$XC" -O2 -H . -Wno-ct-division -o "$W/$C.2" "$W/dv.xc" > "$W/$C.err2" 2>&1
    grep -q "data-dependent time" "$W/$C.err2" && { echo "FAIL ct-div-warn ($C): -Wno-ct-division did not silence it"; fail=1; }
    got=$("$W/$C" 2>/dev/null)
    [ "$got" = "5 14" ] || { echo "FAIL ct-div-warn ($C): printed '$got', want '5 14'"; fail=1; }
done
[ "$fail" = 0 ] && echo "ct-div-warn: ok"
exit $fail
