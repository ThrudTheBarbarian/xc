#!/bin/bash
# c-par-unused-call.sh — a lifted loop's call whose result no one reads
# compiles (#2063): its Vulkan version stored the unused result into a
# variable it never made, and the compile crashed at -O2 and -O3. The crash
# was on the x86-64 and Windows x64 rows; each builds here, and the x86-64
# program runs where the host is one.
#
#   bash tests/driver/c-par-unused-call.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-par-unused-call: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for A in x86_64 win64; do
    for O in 2 3; do
        "$XC" -q -A $A -O$O -o "$W/p-$A-$O" tests/c/par_unused_call.c > "$W/err" 2>&1 \
            || { echo "FAIL c-par-unused-call: does not build for $A at -O$O"; head -5 "$W/err"; exit 1; }
    done
done
if [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ]; then
    got=$("$W/p-x86_64-2" 2>&1)
    [ "$got" = done ] || { echo "FAIL c-par-unused-call: printed '$got', want 'done'"; exit 1; }
fi
echo "c-par-unused-call: ok"
