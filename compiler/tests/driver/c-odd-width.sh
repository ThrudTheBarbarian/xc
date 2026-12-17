#!/bin/bash
# c-odd-width.sh — integers of odd widths in the C and C++ reader (#1672).
# Packed bitfield structs make clang load and store their bits as an i40,
# i48 or i56, and __int128 is an i128. A width the reader holds is read; an
# instruction it does not hold (arithmetic at the odd width, or wider than
# 64 bits) leaves the function to clang. Reading a constant of such a type
# crashed the compile (Csmith: 54 of 300 programs). The same source is
# compiled as C and as C++, at -O0 and -O2.
#
#   bash tests/driver/c-odd-width.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-odd-width: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
want="w3 1 -1
w24 63 211 -100
w40 7424 -7500000
w48 58 -7 469000
w56 -694777 -406307
w64 -35
i128 123 456789abcdef0000
loop 659f8c534741888f c8bc3f44c5313a44
pick 5 1"
cp tests/c/odd_width_ints.c "$W/odd_width_ints.cpp"
fail=0
for SRC in tests/c/odd_width_ints.c "$W/odd_width_ints.cpp"; do
    case "$SRC" in *.cpp) command -v clang++ > /dev/null || continue; L=C++ ;; *) L=C ;; esac
    for O in 0 2; do
        "$XC" -q -O$O -o "$W/o" "$SRC" > "$W/err" 2>&1 \
            || { echo "FAIL c-odd-width $L -O$O: does not build"; tail -3 "$W/err"; fail=1; continue; }
        got=$("$W/o" 2>&1)
        [ "$got" = "$want" ] || { echo "FAIL c-odd-width $L -O$O: printed"; echo "$got"; fail=1; }
    done
done
[ $fail = 0 ] && echo "c-odd-width: ok"
exit $fail
