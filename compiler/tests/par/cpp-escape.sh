#!/bin/bash
# cpp-escape.sh — a C++ escape-time loop runs as lanes, with clang++'s answer.
#
# tests/par/cpp-escape/escape.cpp counts with a size_t (a 64-bit counter) and
# stores through a std::vector's data pointer at zext(i), the shape clang's
# C++ passes hand the outer-loop vectoriser. Its render() must be laned: the
# counter runs in 32-bit lanes under the vector head's guard that the bound
# is below 2^31, and clang's fused multiply-adds (llvm.fmuladd) stay fused in
# the lanes, so every count is the one clang++'s build gives. count() is run
# again with a bound past 2^31, which the guard hands to the scalar loop.
# shapes() and walk() also need the C++ forms of `a && b` (a select of two
# masks) and a 32-bit Trunc of the counter. Built one thread
# (--par-style=cpu) and lifted (auto, XC_PAR=cpu); each loop's function in
# the one-thread build must hold the outer-loop vectoriser's blocks. pull() is
# nbody's C++ shape: a counted inner loop over size_t j to a run-time m, and
# arrays through pointers, which the vector head checks apart at run time; it
# runs apart, with its store overlapping a read range, and with m = 0. Skipped
# without clang++.
#
#   bash tests/par/cpp-escape.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- cpp-escape: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/cpp-escape/escape.cpp
BIG=2147483700
fail=0
# xcc fuses C and C++ multiply-adds as clang marks them; on x86-64 clang++
# only fuses with FMA enabled, so its reference build gets -mfma where the
# CPU has it (arm64 always has it).
FMA=""
[ -r /proc/cpuinfo ] && grep -qw fma /proc/cpuinfo && FMA=-mfma
# At -O1: the answer of the source as clang marks it, which every clang
# gives there. An older clang's -O2 changes one of the answers (Apple clang
# 1700.0.13 folds the float kernels to 3919895531, where -O0, -O1 and a newer
# clang give 4242084939), so an -O2 reference failed a correct build on one
# host.
clang++ -O1 $FMA -std=c++17 -o "$W/ref" "$F" || { echo "FAIL cpp-escape: clang++ does not build it"; exit 1; }
want=$("$W/ref"); wantBig=$("$W/ref" $BIG)
for how in cpu auto; do
    if ! "$XC" -q -O3 -std=c++17 --par-style=$how -H . -o "$W/x" "$F" > "$W/b" 2>&1; then
        echo "FAIL cpp-escape ($how): does not build"; grep -v warning "$W/b" | head -3; fail=1; continue
    fi
    got=$(XC_PAR=cpu "$W/x"); gotBig=$(XC_PAR=cpu "$W/x" $BIG)
    [ "$got" = "$want" ] || { echo "FAIL cpp-escape ($how): gives '$got', clang++'s '$want'"; fail=1; }
    [ "$gotBig" = "$wantBig" ] || { echo "FAIL cpp-escape ($how, n=$BIG): gives '$gotBig', clang++'s '$wantBig'"; fail=1; }
done
# Laned: each loop's function holds the outer-loop vectoriser's blocks (their
# labels end in _esc) in the one-thread build.
if "$XC" -q -O3 -std=c++17 --par-style=cpu -H . -S -o "$W/x.s" "$F" > "$W/b" 2>&1; then
    for fn in render shapes walk count pull chain convv convp; do
        grep -Eq "ZL[0-9]+${fn}[^[:space:]]*_esc" "$W/x.s" \
            || { echo "FAIL cpp-escape: $fn's outer loop is not laned"; fail=1; }
    done
    # castrow's row address and inner index count in different units.
    ! grep -Eq "ZL[0-9]+castrow[^[:space:]]*_esc" "$W/x.s" \
        || { echo "FAIL cpp-escape: castrow's outer loop is laned (a width-changing cast between its row address and its index)"; fail=1; }
    # shift's in[i + 1] has no range the guard could check: never laned.
    ! grep -Eq "ZL[0-9]+shift[^[:space:]]*_esc" "$W/x.s" \
        || { echo "FAIL cpp-escape: shift's outer loop is laned (its read in[i + 1] cannot be checked apart)"; fail=1; }
else
    echo "FAIL cpp-escape: -S does not build"; grep -v warning "$W/b" | head -3; fail=1
fi
[ $fail = 0 ] && echo "--- cpp-escape: pass ---" || echo "--- cpp-escape: FAIL ---"
exit $fail
