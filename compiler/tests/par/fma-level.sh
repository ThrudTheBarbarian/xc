#!/bin/bash
# fma-level.sh — a C or C++ program fuses at one level, as clang's build (#969).
#
# On x86-64 xcc builds a C or C++ program for every level and picks one when
# it loads (-msimd=auto). Each function with a multiply-add to fuse, whichever
# half compiles it (xcc's, or clang's for a function xcc does not read yet),
# has a base body and an AVX2 + FMA one. So the whole program fuses on a CPU
# with FMA and nothing does at the base level. tests/par/fma-level/level.cpp
# has one multiply-add in a function clang compiles (a dynamic exception
# specification) and one in a function with no loop; level.c has one that xcc
# reads. Each must print what clang's build prints: -mfma by default on a CPU
# with FMA, plain under XC_SIMD=base, and under -fsimd-clones=vector (only
# vector functions copied) the base level's. x86-64 with FMA only; skipped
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
for src in level.cpp level.c; do
    F=tests/par/fma-level/$src
    case $src in
        *.cpp) CC=clang++; STD=-std=c++14 ;;
        *)     CC=clang;   STD= ;;
    esac
    $CC -O2 $STD -o "$W/ref0" "$F" 2>/dev/null && $CC -O2 $STD -mfma -o "$W/ref1" "$F" 2>/dev/null \
        || { echo "FAIL fma-level: $CC does not build $src"; fail=1; continue; }
    base=$("$W/ref0"); fma=$("$W/ref1")
    [ "$base" != "$fma" ] || { echo "FAIL fma-level: $src fuses nothing under clang -mfma"; fail=1; }
    if ! XC_C_TRACE=1 "$XC" -q -O3 $STD -H . -o "$W/x" "$F" > "$W/b" 2>&1; then
        echo "FAIL fma-level: $src does not build"; grep -v warning "$W/b" | head -3; fail=1; continue
    fi
    # The C++ case must still have a function in clang's half.
    if [ $src = level.cpp ] && ! grep -q 'left to clang: @_Z6clangsfffi' "$W/b"; then
        echo "FAIL fma-level: clangs() is no longer left to clang; give the test another function xcc does not read"; fail=1
    fi
    got=$("$W/x");                  [ "$got" = "$fma" ]  || { echo "FAIL fma-level: $src gives '$got', clang -mfma's '$fma'"; fail=1; }
    got=$(XC_SIMD=base "$W/x");     [ "$got" = "$base" ] || { echo "FAIL fma-level: $src at base gives '$got', clang's '$base'"; fail=1; }
    "$XC" -q -O3 $STD -fsimd-clones=vector -H . -o "$W/v" "$F" > "$W/b" 2>&1 || { echo "FAIL fma-level: $src -fsimd-clones=vector does not build"; fail=1; continue; }
    got=$("$W/v");                  [ "$got" = "$base" ] || { echo "FAIL fma-level: $src -fsimd-clones=vector gives '$got', the base level's '$base'"; fail=1; }
done
[ $fail = 0 ] && echo "--- fma-level: pass ---" || echo "--- fma-level: FAIL ---"
exit $fail
