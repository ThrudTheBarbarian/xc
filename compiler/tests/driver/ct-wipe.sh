#!/bin/bash
# ct-wipe.sh — a `:constantTime` function keeps its wipes (#1040, rule 3).
# A local buffer that is filled and then zeroed but never read is exactly
# what dead-code's write-only-locals rule removes: at -O2 the plain copy
# keeps none of its eight byte stores (the control), and the same function
# marked `:constantTime` keeps all eight, the four zeroing ones included.
# Both compilers, arm64 listings; the program must print the same answer.
#
#   bash tests/driver/ct-wipe.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/wipe.xc" <<'XC'
#import "Stdio.xc"
u32 mixPlain(u32 x)
{
    u8 tmp[4];
    tmp[0] = (u8)x; tmp[1] = (u8)(x >> 8); tmp[2] = (u8)(x >> 16); tmp[3] = (u8)(x >> 24);
    tmp[0] = (u8)0; tmp[1] = (u8)0; tmp[2] = (u8)0; tmp[3] = (u8)0;
    return x * (u32)3;
}
u32 mixCt(u32 x) : constantTime
{
    u8 tmp[4];
    tmp[0] = (u8)x; tmp[1] = (u8)(x >> 8); tmp[2] = (u8)(x >> 16); tmp[3] = (u8)(x >> 24);
    tmp[0] = (u8)0; tmp[1] = (u8)0; tmp[2] = (u8)0; tmp[3] = (u8)0;
    return x * (u32)3;
}
i32 main(void)
{
    Stdio.printf("%u %u\n", mixPlain((u32)7), mixCt((u32)7));
    return 0;
}
XC
body() { awk -v f="_$2:" '$0 == f {p = 1; next} p && /^_[A-Za-z0-9_$]+:$/ {exit} p' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -A arm64 -H . -S -o "$W/$C.s" "$W/wipe.xc" > "$W/e" 2>&1 \
        || { echo "FAIL ct-wipe ($C): does not build: $(head -c 200 "$W/e")"; fail=1; continue; }
    np=$(body "$W/$C.s" mixPlain | grep -cE "^[[:space:]]*strb")
    nc=$(body "$W/$C.s" mixCt | grep -cE "^[[:space:]]*strb")
    [ "$np" = 0 ] || { echo "FAIL ct-wipe ($C): the control kept $np byte stores (write-only locals did not fire), so the test proves nothing"; fail=1; }
    [ "$nc" -ge 8 ] || { echo "FAIL ct-wipe ($C): the :constantTime copy kept $nc of its 8 byte stores"; fail=1; }
    if [ "$(uname -m)" = arm64 ]; then
        "$XC" -q -O2 -H . -o "$W/$C.bin" "$W/wipe.xc" > /dev/null 2>&1
        got=$("$W/$C.bin")
        [ "$got" = "21 21" ] || { echo "FAIL ct-wipe ($C): printed '$got', want '21 21'"; fail=1; }
    fi
done
[ "$fail" = 0 ] && echo "ct-wipe: ok"
exit $fail
