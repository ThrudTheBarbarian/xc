#!/bin/bash
# c-data-align16.sh — a data section's alignment from the half clang compiles
# is kept by the in-house linker (2026-11-30). clang stores a 16-byte array
# global with one q-register store through @PAGEOFF, relying on its section's
# 16-byte alignment; the linker packed every data section on 8 and refused
# the relocation. Found by Csmith (seed 3652). The layout that trips it is
# Darwin's (Mach-O), so off macOS this checks only that the program is right.
#
#   bash tests/driver/c-data-align16.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-data-align16: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
want="g_11 sum 0
g_75 sum 45
46 11 22 33 44"
for O in 0 2; do
    "$XC" -q -O$O -o "$W/a$O" tests/c/data_align16.c > "$W/err" 2>&1 \
        || { echo "FAIL c-data-align16: does not build at -O$O"; grep -i error "$W/err"; exit 1; }
    got=$("$W/a$O" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-data-align16 -O$O: printed '$got', want '$want'"; exit 1; }
done
echo "c-data-align16: ok"
