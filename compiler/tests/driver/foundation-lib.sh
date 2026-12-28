#!/bin/bash
# foundation-lib.sh — an xc program built with --foundation-lib takes the
# standard library from the target's libRuntimeSupport (#566): it links the
# library, compiles none of its files, and behaves as when built from source:
# collections, a String, a Data held by value, a class of its own archived
# through the library's Coder and made by name. Its executable is smaller.
#
#   bash tests/driver/foundation-lib.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "foundation-lib: skipped (runs on arm64 macOS)"; exit 0; }
XC=${XC:-bin/osx/xcc-xc}
D=tests/driver/foundation-lib
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
WANT='2 two 7 2 42 Pt'
fail=0
"$XC" -q -O2 -H . -o "$W/src" $D/prog.xc > "$W/out" 2>&1 || { echo "FAIL foundation-lib: no build from source"; head -3 "$W/out"; exit 1; }
"$XC" -q -O2 -H . --foundation-lib -o "$W/lib" $D/prog.xc > "$W/out" 2>&1 || { echo "FAIL foundation-lib: no build with the flag"; head -3 "$W/out"; exit 1; }
for v in src lib; do
    got=$(perl -e 'alarm 30; exec @ARGV' "$W/$v" 2>&1)
    [ "$got" = "$WANT" ] || { echo "FAIL foundation-lib: $v printed '$got'"; fail=1; }
done
otool -L "$W/lib" | grep -q "libRuntimeSupport" || { echo "FAIL foundation-lib: the program does not link libRuntimeSupport"; fail=1; }
nm "$W/lib" | grep -q " T _Array\$add" && { echo "FAIL foundation-lib: the program compiled Array"; fail=1; }
# Array.get is a carried leaf: its body is inlined where that pays, and is
# never emitted into the program (#566).
nm "$W/lib" | grep -q " T _Array\$get" && { echo "FAIL foundation-lib: the program emitted Array.get's body"; fail=1; }
s1=$(stat -f %z "$W/src"); s2=$(stat -f %z "$W/lib")
[ "$s2" -lt "$s1" ] || { echo "FAIL foundation-lib: not smaller ($s2 >= $s1 bytes)"; fail=1; }
[ $fail = 0 ] && echo "foundation-lib: ok ($s1 -> $s2 bytes)"
exit $fail
