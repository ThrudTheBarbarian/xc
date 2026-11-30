#!/bin/bash
# cpp-uitofp-nneg.sh — `uitofp nneg` is read as a signed conversion (#705).
# After the C++ path's passes clang marks an unsigned-to-float conversion
# `nneg` where the operand is known not negative (i % 2048 and i >> 11 on a
# size_t, perlin.cpp's pixel coordinates); a negative operand is poison, so
# the signed conversion is exact and one instruction, where the unsigned
# 64-bit one is nine. Checks: the answers (u64 values from 2^63 up included,
# which are not marked), the two marked conversions in pixels() read as
# SIToFp, and bigs()'s unmarked one kept as UIToFp.
#
#   bash tests/driver/cpp-uitofp-nneg.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang++ > /dev/null || { echo "--- cpp-uitofp-nneg: skipped (no clang++) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
want="3070.5 9000416.0 18446744073709551616 27670116110564327424"
SRC=tests/driver/cpp-uitofp-nneg/uitofp_nneg.cpp
"$XC" -q -O2 -o "$W/f" "$SRC" || { echo "FAIL cpp-uitofp-nneg: does not build"; exit 1; }
got=$("$W/f")
[ "$got" = "$want" ] || { echo "FAIL cpp-uitofp-nneg: printed '$got'"; fail=1; }
# The IR checks only where this clang writes the mark: an older one may not.
# The IR is the host target's (a cross target may need headers this host has
# not got).
if clang++ -O1 -fno-unroll-loops -fno-vectorize -fno-slp-vectorize -S -emit-llvm -o - "$SRC" 2> /dev/null | grep -q 'uitofp nneg'; then
    "$XC" -q -O2 --emit-ir -o "$W/x" "$SRC" 2> "$W/c.ir"
    fn() { awk -v f="$1" '$0 ~ "function _Z[0-9]+" f "[a-zA-Z]*\\(" {on=1} on && /^  }/ {on=0} on' "$W/c.ir"; }
    s=$(fn pixels | grep -c 'SIToFp'); u=$(fn pixels | grep -c 'UIToFp')
    [ "$s" = 2 ] && [ "$u" = 0 ] || { echo "FAIL cpp-uitofp-nneg: pixels() has $s SIToFp and $u UIToFp, want 2 and 0"; fail=1; }
    u=$(fn bigs | grep -c 'UIToFp')
    [ "$u" = 1 ] || { echo "FAIL cpp-uitofp-nneg: bigs() has $u UIToFp, want 1"; fail=1; }
else
    echo "cpp-uitofp-nneg: IR checks skipped: this clang writes no uitofp nneg"
fi
[ "$fail" = 0 ] && echo "cpp-uitofp-nneg: ok"
exit $fail
