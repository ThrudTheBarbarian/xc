#!/bin/bash
# ct-select-retro.sh — a select in a `:constantTime` function is branchless
# on m68k and xt6502 (#1040, rule 1). Neither CPU has a conditional move, so
# a plain select branches around a copy (`.Lsel..` on m68k, `.Lselfalse_` on
# xt6502); in a `:constantTime` function the condition becomes a mask and the
# result is f ^ ((t ^ f) & mask). The plain copy is the control: it must
# still branch. u8, u16, u32 and i64 results (and an f64 on m68k), both
# compilers, and the program's answers on each simulator.
#
#   bash tests/driver/ct-select-retro.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
mk() {  # $1 = 1 for the f64 part (m68k only)
cat <<'XC'
#import "Stdio.xc"
u32 selPlain(u32 a, u32 b, u32 k)
{
    return k > (u32)2 ? a + (u32)1 : b;
}
u32 selCt(u32 a, u32 b, u32 k) : constantTime
{
    u8 x = k > (u32)2 ? (u8)a : (u8)b;
    u16 y = (k & (u32)1) == (u32)1 ? (u16)(a * (u32)3) : (u16)b;
    i64 z = k == (u32)1 ? (i64)a - (i64)100000 : (i64)b << 20;
    u32 w = k != (u32)0 ? a ^ b : a + b;
    return (u32)x + (u32)y + (u32)(z >> 8) + w;
}
XC
[ "$1" = 1 ] && cat <<'XC'
f64 selCt64(f64 a, f64 b, bool c) : constantTime
{
    f64 d = a - b;
    return c ? d : b + 1.0;
}
XC
cat <<'XC'
i32 main(void)
{
    u32 s = (u32)0;
    for (u32 k in 0..4)
        s = s * (u32)7 + selPlain(k, (u32)9, k) + selCt((u32)200 + k, (u32)5, k);
XC
[ "$1" = 1 ] && echo '    i32 f = (i32)selCt64(10.0, 3.0, true) + (i32)selCt64(10.0, 3.0, false);' || echo '    i32 f = 11;'
cat <<'XC'
    Stdio.printf("%u %d\n", s, f);
    return 0;
}
XC
}
mk 1 > "$W/m.xc"; mk 0 > "$W/x.xc"
want=$(python3 - <<'PY'
M=2**32
def selCt(a,b,k):
    x=(a if k>2 else b)&255
    y=((a*3) if (k&1)==1 else b)&65535
    z=(a-100000) if k==1 else (b<<20)
    w=(a^b) if k!=0 else (a+b)
    return (x+y+((z>>8)&(M-1))+w)%M
s=0
for k in range(4):
    p=(k+1) if k>2 else 9
    s=(s*7+p+selCt(200+k,5,k))%M
print(s, 11)
PY
)
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    # m68k
    "$XC" -q -O2 -A m68k -H . -S -o "$W/$C.m.s" "$W/m.xc" > "$W/e" 2>&1 || { echo "FAIL ct-select-retro ($C m68k): no build: $(head -c 200 "$W/e")"; fail=1; }
    body() { awk -v f="$2" '$0 ~ "^"f":" {p = 1; next} p && /^_?[A-Za-z][A-Za-z0-9_$]*:/ && $0 !~ /^\./ {exit} p' "$1"; }
    if [ -s "$W/$C.m.s" ]; then
        grep -q "\.Lsel" "$W/$C.m.s" || { echo "FAIL ct-select-retro ($C m68k): the control has no select branch, so the test proves nothing"; fail=1; }
        for f in selCt selCt64; do
            b=$(body "$W/$C.m.s" "_?$f")
            [ -n "$b" ] || { echo "FAIL ct-select-retro ($C m68k): no body for $f"; fail=1; continue; }
            echo "$b" | grep -q "\.Lsel" && { echo "FAIL ct-select-retro ($C m68k): $f branches"; fail=1; }
        done
    fi
    if [ -x bin/$PLAT/xcc-sim-68k ]; then
        if "$XC" -q -O2 -A m68k -H . -o "$W/$C.prg" "$W/m.xc" > "$W/e" 2>&1; then
            got=$(bin/$PLAT/xcc-sim-68k "$W/$C.prg" 2>/dev/null | tr -d '\r' | sed '/^$/d')
            [ "$got" = "$want" ] || { echo "FAIL ct-select-retro ($C m68k): printed '$got', want '$want'"; fail=1; }
            [ -n "${CT_VERBOSE:-}" ] && echo "  $C m68k ran: $got"
        else echo "FAIL ct-select-retro ($C m68k): no program: $(head -c 200 "$W/e")"; fail=1; fi
    fi
    # xt6502
    "$XC" -q -O2 -A 6502 -H . -S -o "$W/$C.x.s" "$W/x.xc" > "$W/e" 2>&1 || { echo "FAIL ct-select-retro ($C xt6502): no build: $(head -c 200 "$W/e")"; fail=1; }
    if [ -s "$W/$C.x.s" ]; then
        grep -q "Lselfalse_" "$W/$C.x.s" || { echo "FAIL ct-select-retro ($C xt6502): the control has no select branch, so the test proves nothing"; fail=1; }
        b=$(body "$W/$C.x.s" "_?selCt")
        [ -n "$b" ] || { echo "FAIL ct-select-retro ($C xt6502): no body for selCt"; fail=1; }
        echo "$b" | grep -q "Lselfalse_" && { echo "FAIL ct-select-retro ($C xt6502): selCt branches"; fail=1; }
    fi
    if [ -x bin/$PLAT/xcc-sim-6502 ]; then
        if "$XC" -q -O2 -A 6502 -H . -o "$W/$C.xex" "$W/x.xc" > "$W/e" 2>&1; then
            got=$( (cd "$W" && "$ROOT/bin/$PLAT/xcc-sim-6502" -m xt -d "$W/$C.xex" < /dev/null 2>/dev/null) | tr -d '\r' | sed '/^$/d')
            [ "$got" = "$want" ] || { echo "FAIL ct-select-retro ($C xt6502): printed '$got', want '$want'"; fail=1; }
            [ -n "${CT_VERBOSE:-}" ] && echo "  $C xt6502 ran: $got"
        else echo "FAIL ct-select-retro ($C xt6502): no program: $(head -c 200 "$W/e")"; fail=1; fi
    fi
done
[ "$fail" = 0 ] && echo "ct-select-retro: ok"
exit $fail
