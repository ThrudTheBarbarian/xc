#!/bin/bash
# par-retro.sh — par blocks on the targets with no threads (#1048): a
# reduction on the m68k and the 6502, and on the m68k a program with both a
# tensor expression and a par block (TensorPar.xc and Par.xc in one unit).
# Each runs on its simulator at -O0 and -O2.
#
#   bash tests/driver/par-retro.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
SIM68=${SIM68:-bin/$PLAT/xcc-sim-68k}
SIM65=${SIM65:-bin/$PLAT/xcc-sim-6502}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/red.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
{
    u32 w = (u32)0;
    par p :reduce(+ w) { for (u32 i in 0..10) w = w + i; }
    Stdio.printf("%u\n", w);
    return 0;
}
XC
cat > "$W/tp.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
i32 main(void)
{
    tensor<f32, 1> a = new tensor<f32, 1>(4);
    a[0] = 1.5;
    tensor<f32, 1> b = a + a;
    u32 w = (u32)0;
    par p :reduce(+ w) { for (u32 i in 0..10) w = w + i; }
    Stdio.printf("%u %d\n", w, (i32)b[0]);
    return 0;
}
XC
ran=0
for o in -O0 -O2; do
    if [ -x "$SIM68" ]; then
        ran=1
        for t in red:45 "tp:45 3"; do
            f=${t%%:*}; want=${t#*:}
            "$XC" -q $o -A m68k -H . -o "$W/$f.prg" "$W/$f.xc" > "$W/e" 2>&1 \
                || { echo "FAIL m68k $f $o: no build: $(grep -v '^ ' "$W/e" | head -c 300)"; fail=1; continue; }
            got=$(timeout 60 "$SIM68" "$W/$f.prg" 2>&1)
            [ "$got" = "$want" ] || { echo "FAIL m68k $f $o: got '$got', want '$want'"; fail=1; }
        done
    fi
    if [ -x "$SIM65" ]; then
        ran=1
        "$XC" -q $o -A xt6502 -H . -o "$W/red.xex" "$W/red.xc" > "$W/e" 2>&1 \
            || { echo "FAIL xt6502 red $o: no build: $(grep -v '^ ' "$W/e" | head -c 300)"; fail=1; continue; }
        got=$(timeout 120 "$SIM65" -d "$W/red.xex" 2>/dev/null | tr -s ' \n' ' ' | sed 's/ $//')
        [ "$got" = "45" ] || { echo "FAIL xt6502 red $o: got '$got', want '45'"; fail=1; }
    fi
done
[ $ran = 1 ] || { echo "par-retro: no 68000 or 6502 simulator, skipped"; exit 0; }
[ $fail = 0 ] && echo "--- par-retro: ok ---"
exit $fail
