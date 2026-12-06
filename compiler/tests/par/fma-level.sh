#!/bin/bash
# fma-level.sh — a C or C++ program fuses at one level, as clang's build (#969).
#
# On x86-64 xcc builds a C or C++ program for every level and picks one when
# it loads (-msimd=auto). Each function with a multiply-add to fuse, whichever
# half compiles it (xcc's, or clang's for a function xcc does not read yet),
# has a base body and an AVX2 + FMA one. So the whole program fuses on a CPU
# with FMA and nothing does at the base level. tests/par/fma-level/level.cpp
# has a multiply-add in a function with a loop and one in a function with no
# loop, which the C++ build leaves to clang; level.c has one that xcc reads. Each must print what clang's build prints: -mfma by default on a CPU
# with FMA, plain under XC_SIMD=base; under -fsimd-clones=vector (only vector
# functions copied, as before #969) clang's half runs at the base level. x86-64 with FMA only; skipped
# without clang.
#
#   bash tests/par/fma-level.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$(uname -m)" in
    x86_64|amd64) ;;
    *) echo "--- fma-level: skipped (x86-64 only) ---"; exit 0 ;;
esac
grep -qw fma /proc/cpuinfo 2>/dev/null || { echo "--- fma-level: skipped (no FMA) ---"; exit 0; }
clang++ --version >/dev/null 2>&1 || { echo "--- fma-level: skipped (no clang++) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for src in level.cpp level.c handler.cpp; do
    F=tests/par/fma-level/$src
    case $src in
        *.cpp) CC=clang++; STD=-std=c++14 ;;
        *)     CC=clang;   STD= ;;
    esac
    $CC -O2 $STD -o "$W/ref0" "$F" 2>/dev/null && $CC -O2 $STD -mfma -o "$W/ref1" "$F" 2>/dev/null \
        || { echo "FAIL fma-level: $CC does not build $src"; fail=1; continue; }
    base=$("$W/ref0"); fma=$("$W/ref1")
    [ "$base" != "$fma" ] || { echo "FAIL fma-level: $src fuses nothing under clang -mfma"; fail=1; }
    if ! XC_C_KEEP="$W/k" "$XC" -q -O3 $STD -H . -o "$W/x" "$F" > "$W/b" 2>&1; then
        echo "FAIL fma-level: $src does not build"; grep -v warning "$W/b" | head -3; fail=1; continue
    fi
    # The C++ case must have a multiply-add in clang's half: xccs().
    if [ $src = level.cpp ] && ! grep -q '^define.*@_Z4xccsfff' "$W/k.rest.ll"; then
        echo "FAIL fma-level: xccs() is not in clang's half; give the test another function clang compiles"; fail=1
    fi
    got=$("$W/x");                  [ "$got" = "$fma" ]  || { echo "FAIL fma-level: $src gives '$got', clang -mfma's '$fma'"; fail=1; }
    got=$(XC_SIMD=base "$W/x");     [ "$got" = "$base" ] || { echo "FAIL fma-level: $src at base gives '$got', clang's '$base'"; fail=1; }
    "$XC" -q -O3 $STD -fsimd-clones=vector -H . -o "$W/v" "$F" > "$W/b" 2>&1 || { echo "FAIL fma-level: $src -fsimd-clones=vector does not build"; fail=1; continue; }
    # Only vector functions copied: clang's half runs at the base level, and
    # xcc's functions keep their copies as before (a loop's avx2 copy with a
    # multiply-add to fuse stays): level.cpp's clangs() fuses, xccs() does not.
    vwant=$base
    [ $src = level.cpp ] && vwant="$(echo "$fma" | cut -d' ' -f1) $(echo "$base" | cut -d' ' -f2)"
    [ $src = handler.cpp ] && vwant=$fma
    got=$("$W/v");                  [ "$got" = "$vwant" ] || { echo "FAIL fma-level: $src -fsimd-clones=vector gives '$got', not '$vwant'"; fail=1; }
done
[ $fail = 0 ] && echo "--- fma-level: pass ---" || echo "--- fma-level: FAIL ---"
exit $fail
