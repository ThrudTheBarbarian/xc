#!/bin/bash
# c-f0x.sh — floating-point constants in LLVM 23's spelling, `f0x` and the
# value's own bits: a double's 16 hex digits, a float's 8 (#1092: the reader
# took only the float's, and a double went to the decimal reader and came out
# another number; SQLite's float formatting printed 24.75 as 0.0e+399). The
# reader is given tests/par/c-ll/f0x-double.ll through XC_C_LL; the program
# prints 29. Skipped where there is no clang. Self-hosted compiler only.
#
#   bash tests/par/c-f0x.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang --version >/dev/null 2>&1; then
    echo "--- c-f0x: skipped (no clang) ---"
    exit 0
fi
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
echo 'int main(void) { return 0; }' > "$W/stub.c"
XC_C_LL="$PWD/tests/par/c-ll/f0x-double.ll" "$XC" -q -O2 -H . -o "$W/t" "$W/stub.c" > "$W/b" 2>&1 \
    || { echo "FAIL c-f0x: does not build"; head -3 "$W/b"; echo "--- c-f0x: FAIL ---"; exit 1; }
got=$("$W/t")
[ "$got" = "29" ] && { echo "--- c-f0x: pass ---"; exit 0; }
echo "FAIL c-f0x: prints '$got', not 29"
echo "--- c-f0x: FAIL ---"
exit 1
