#!/bin/bash
# loop-wrap.sh — a counted loop whose counter wraps before its condition can
# fail never ends, at every optimisation level (#2038): the optimiser worked
# out a trip count in wider arithmetic and made `for (u8 i in 250...255)`
# finite. Such loops must still be running after two seconds; loops that do
# end still give their sums. The host target.
#
#   bash tests/driver/loop-wrap.sh        (XC= another driver)
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
runs_on() {   # name, source: the program must not finish in 2 s
    printf '%s\n' "$2" > "$W/$1.xc"
    for O in 0 2; do
        "$XC" -q -O$O -H . -o "$W/$1" "$W/$1.xc" > "$W/$1.log" 2>&1 \
            || { echo "FAIL loop-wrap $1 -O$O: does not build"; head -3 "$W/$1.log"; fail=1; continue; }
        out=$(perl -e 'alarm 2; exec @ARGV' "$W/$1" x 2>/dev/null); rc=$?
        [ $rc = 0 ] && { echo "FAIL loop-wrap $1 -O$O: the loop ended and printed '$out'"; fail=1; }
    done
}
gives() {     # name, source, expected output
    printf '%s\n' "$2" > "$W/$1.xc"
    for O in 0 2; do
        "$XC" -q -O$O -H . -o "$W/$1" "$W/$1.xc" > "$W/$1.log" 2>&1 \
            || { echo "FAIL loop-wrap $1 -O$O: does not build"; head -3 "$W/$1.log"; fail=1; continue; }
        out=$(perl -e 'alarm 5; exec @ARGV' "$W/$1" 2>&1)
        [ "$out" = "$3" ] || { echo "FAIL loop-wrap $1 -O$O: printed '$out', want '$3'"; fail=1; }
    done
}
H='#import "Stdio.xc"'
runs_on u8_literal "$H
i32 main(void) { u32 a = (u32)0; for (u8 i in 250...255) { a = a + (u32)i; } Stdio.printf(\"%u\\n\", a); return 0; }"
runs_on u8_variable "$H
i32 main(i32 argc, u8** argv) { u8 n = (u8)(argc * 127 + 1); u32 a = (u32)0; for (u8 i = (u8)0; i <= n; i++) { a = a + (u32)i; } Stdio.printf(\"%u\\n\", a); return 0; }"
runs_on u16_literal "$H
i32 main(void) { u32 a = (u32)0; for (u16 i in 65530...65535) { a = a + (u32)i; } Stdio.printf(\"%u\\n\", a); return 0; }"
gives u8_to_254 "$H
i32 main(void) { u32 a = (u32)0; for (u8 i in 250...254) { a = a + (u32)i; } Stdio.printf(\"%u\\n\", a); return 0; }" 1260
gives i32_to_255 "$H
i32 main(void) { u32 a = (u32)0; for (i32 i in 250...255) { a = a + (u32)i; } Stdio.printf(\"%u\\n\", a); return 0; }" 1515
[ $fail = 0 ] && echo "loop-wrap: ok" || exit 1
