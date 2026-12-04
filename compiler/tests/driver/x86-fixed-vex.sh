#!/bin/bash
# x86-fixed-vex.sh — a build for one AVX level is VEX throughout (#986).
# Under -mavx2 or -msimd=avx512 every function's scalar float code takes the
# VEX forms, as an AVX copy of a dispatching build does, not only a function
# with a wide register: its fused multiply-adds are VEX already, and legacy
# SSE beside them costs a transition or a false dependency on many x86-64
# CPUs. x86-fixed-vex/scalar.xc's float code has no wide register. Both
# compilers' assembly must have no legacy scalar SSE at either level, and
# must be the same text.
#
#   bash tests/driver/x86-fixed-vex.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=bin/$PLAT/xcc; XC=${XC:-bin/$PLAT/xcc-xc}
SRC=tests/driver/x86-fixed-vex/scalar.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for lv in -mavx2 -msimd=avx512; do
    for c in "$REF" "$XC"; do
        [ -x "$c" ] || continue
        o="$W/$(basename "$c")$lv.s"
        "$c" -q -A x86_64 -O2 $lv -H . -S -o "$o" "$SRC" || { echo "FAIL x86-fixed-vex: $c $lv gives no assembly"; fail=1; continue; }
        n=$(grep -cE $'^\t(addss|subss|mulss|divss|addsd|subsd|mulsd|divsd|movaps|movss|movsd|cvtsi2ss|cvtsi2sd|xorps)\t' "$o")
        [ "$n" = 0 ] || { echo "FAIL x86-fixed-vex: $c $lv keeps $n legacy SSE instructions:"; grep -E $'^\t(addss|subss|mulss|divss|movaps|movss|cvtsi2ss|xorps)\t' "$o" | head -4; fail=1; }
    done
    if [ -x "$REF" ] && [ -x "$XC" ]; then
        cmp -s "$W/$(basename "$REF")$lv.s" "$W/$(basename "$XC")$lv.s" || { echo "FAIL x86-fixed-vex: the two compilers differ under $lv"; fail=1; }
    fi
done
[ $fail = 0 ] && echo "--- x86-fixed-vex: pass ---" || echo "--- x86-fixed-vex: FAIL ---"
exit $fail
