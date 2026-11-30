#!/bin/bash
# c-signext-args.sh — signed and unsigned narrow arguments from code xcc
# compiles to a function clang compiles (2026-11-30). clang marks a signed
# char or short parameter `signext` and reads the whole register; on x86-64
# xcc passed every narrow argument zero-extended, so -1 as an int16_t arrived
# as 65535. Found by Csmith (seeds 1264 and 2200). It checks the host's
# target, so the x86-64 case runs on an x86-64 host.
#
#   bash tests/driver/c-signext-args.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
command -v clang > /dev/null || { echo "--- c-signext-args: skipped (no clang) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
want="25560536 -1
200008 -300"
for O in 0 2; do
    XC_C_TRACE=1 "$XC" -q -O$O -o "$W/s$O" tests/c/signext_args.c 2> "$W/trace" \
        || { echo "FAIL c-signext-args: does not build at -O$O"; cat "$W/trace"; exit 1; }
    grep -q 'left to clang: @clang_side' "$W/trace" \
        || { echo "FAIL c-signext-args: clang_side is no longer left to clang, so the test checks nothing"; exit 1; }
    got=$("$W/s$O" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-signext-args -O$O: printed '$got', want '$want'"; exit 1; }
done
echo "c-signext-args: ok"
