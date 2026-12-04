#!/bin/bash
# c-widen-sum.sh — a C/C++ loop summing bytes or halfwords into a 32-bit
# int is a widening sum, as the same loop over xc's u8 is (#1000): clang
# reads `unsigned char` as i8 and zero-extends it, and the reader types the
# load unsigned, so the vectoriser sees the xc shape. On x86-64 each of
# tests/par/c-widen-sum/sum.cpp's three sums gets AVX2 and AVX-512 copies
# (checked by building for x86-64, on any host that can), and every copy
# this host runs, and the blocks on the GPU, give clang++'s output. Skipped
# without clang++.
#
#   bash tests/par/c-widen-sum.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- c-widen-sum: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/c-widen-sum/sum.cpp
fail=0
clang++ -O2 -o "$W/ref" "$F" || { echo "FAIL c-widen-sum: clang++ does not build sum.cpp"; exit 1; }
want=$("$W/ref")
# The x86-64 copies, from a build for x86-64 (this host's own, or a cross
# build where the x86-64 C++ headers are installed).
if "$XC" -q -A x86_64 -O3 --par-style=cpu -H . -o "$W/x" "$F" > "$W/xb" 2>&1; then
    for f in bsum csum hsum; do
        for c in avx2 avx512; do
            nm "$W/x" | grep -qE " _ZL4${f}[A-Za-z]*(\\\$m[0-9a-f]+)?\\\$$c\$" \
                || { echo "FAIL c-widen-sum: $f has no \$$c copy"; fail=1; }
        done
    done
else
    echo "--- c-widen-sum: no x86-64 build here (no x86-64 C++ headers); copies not checked ---"
fi
copies=" base"
[ "$(uname -m)" = x86_64 ] && grep -qw avx2 /proc/cpuinfo 2>/dev/null && copies="$copies avx2"
[ "$(uname -m)" = x86_64 ] && grep -qw avx512bw /proc/cpuinfo 2>/dev/null && copies="$copies avx512"
for ps in cpu auto; do
    "$XC" -q -O3 --par-style=$ps -H . -o "$W/t.$ps" "$F" > "$W/b.$ps" 2>&1 \
        || { echo "FAIL c-widen-sum: does not build (--par-style=$ps)"; grep -v warning "$W/b.$ps" | head -3; fail=1; continue; }
    for simd in "" $copies; do
        got=$(XC_SIMD=$simd "$W/t.$ps" 2>/dev/null)
        [ "$got" = "$want" ] || { echo "FAIL c-widen-sum: --par-style=$ps XC_SIMD=${simd:-default} differs from clang++:"; diff <(echo "$want") <(echo "$got") | head -6; fail=1; }
    done
done
# The blocks on the GPU, where there is one (the CPU's threads otherwise).
got=$(XC_PAR=gpu "$W/t.auto" 2>/dev/null)
[ "$got" = "$want" ] || { echo "FAIL c-widen-sum: XC_PAR=gpu differs from clang++:"; diff <(echo "$want") <(echo "$got") | head -6; fail=1; }
[ $fail = 0 ] && echo "--- c-widen-sum: pass ---" || echo "--- c-widen-sum: FAIL ---"
exit $fail
