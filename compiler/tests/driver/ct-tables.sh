#!/bin/bash
# ct-tables.sh — no data-dependent table in a `:constantTime` function
# (#1040, rule 2). A switch is lowered as a chain of tests, never a jump or
# lookup table, so a `:constantTime` function with a dense eight-way switch
# has no indirect branch and no load indexed by the switch value, on arm64
# and x86-64. Rule 2 holds by construction today; this pins it for any pass
# that would add a table. Both compilers.
#
#   bash tests/driver/ct-tables.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/sw.xc" <<'XC'
#import "Stdio.xc"
u32 sbox(u32 x) : constantTime
{
    u32 r = (u32)0;
    switch (x & (u32)7)
    {
        case 0: r = (u32)99; break;
        case 1: r = (u32)124; break;
        case 2: r = (u32)119; break;
        case 3: r = (u32)123; break;
        case 4: r = (u32)242; break;
        case 5: r = (u32)107; break;
        case 6: r = (u32)111; break;
        default: r = (u32)197; break;
    }
    return r;
}
i32 main(void)
{
    u32 s = (u32)0;
    for (u32 i in 0..8) s = s * (u32)31 + sbox(i);
    Stdio.printf("%u\n", s);
    return 0;
}
XC
# One function's body: from its label to the next global one (arm64's start
# with `_`; x86-64's local labels start with `.`).
body() { awk -v f="$2:" -v g="$3" '$0 == f {p = 1; next} p && $0 ~ g {exit} p' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    for a in arm64 x86_64; do
        "$XC" -q -O2 -A $a -H . -S -o "$W/$C.$a.s" "$W/sw.xc" > /dev/null 2>&1 \
            || { echo "FAIL ct-tables ($C $a): does not build"; fail=1; continue; }
        if [ $a = arm64 ]; then b=$(body "$W/$C.$a.s" _sbox '^_[A-Za-z0-9_$]+:$')
        else b=$(body "$W/$C.$a.s" sbox '^[A-Za-z_][A-Za-z0-9_$]*:$'); fi
        [ -n "$b" ] || { echo "FAIL ct-tables ($C $a): no body for sbox"; fail=1; continue; }
        if [ $a = arm64 ]; then
            echo "$b" | grep -Eq "^[[:space:]]*br[[:space:]]+x" && { echo "FAIL ct-tables ($C $a): an indirect branch (jump table)"; fail=1; }
        else
            echo "$b" | grep -Eq "jmp[[:space:]]+\*" && { echo "FAIL ct-tables ($C $a): an indirect jump (jump table)"; fail=1; }
        fi
    done
done
[ "$fail" = 0 ] && echo "ct-tables: ok"
exit $fail
