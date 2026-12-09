#!/bin/bash
# use-self-stub.sh — a stand-in source file that names its own library
# (#1241). A build that uses a prebuilt library can put stubs on its -I path,
# one per library source file, each `#use <Lib>`. The stub named Lib.xc then
# answered `#import <Lib>` with itself — an import of a file already imported,
# so nothing — and the library's interface was never read: its structs were not
# type names, and the first local declared with one failed to parse
# ("Expected ';'"). An import that resolves to the importing file is now passed
# over, and the search goes on to the library.
#
# libItLib (itlib.xc, --emit-lib) is built; the client #uses it with stubs/
# on its -I path holding ItLib.xc (`#use <ItLib>`), declares the library's
# struct as locals, and runs (arm64 macOS). Each compiler in XCCS is checked.
#
#   bash tests/crossmod/use-self-stub.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"
T="$ROOT/tests/crossmod"
XCCS=${XCCS:-"xcc xcc-xc"}
[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "use-self-stub: skipped (runs on arm64 macOS)"; exit 0; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
WANT=$'frame 4 5 100 50\nmade 9 8 2 3\narea 6 sum 21 blue 11'
fail=0
for c in $XCCS; do
    d="$TMP/$c"; mkdir -p "$d/stubs"
    printf '#use <ItLib>\n' > "$d/stubs/ItLib.xc"
    if ! ( cd "$d" && "$BIN/$c" --emit-lib -A arm64 -H "$ROOT" -q -o libItLib.dylib "$T/itlib.xc" ) > "$d/lib.txt" 2>&1; then
        echo "FAIL  $c: the library did not build: $(head -c 300 "$d/lib.txt")"; fail=1; continue
    fi
    if ! ( cd "$d" && "$BIN/$c" -A arm64 -H "$ROOT" -q -L . -I stubs -o client "$T/itclient.xc" ) > "$d/client.txt" 2>&1; then
        echo "FAIL  $c: the client did not build: $(sed 's/\x1b\[[0-9;]*m//g' "$d/client.txt" | grep -m1 error)"; fail=1; continue
    fi
    got=$(cd "$d" && ./client 2>&1)
    if [ "$got" = "$WANT" ]; then echo "ok    $c"; else echo "FAIL  $c: printed '$got'"; fail=1; fi
done
[ "$fail" = 0 ] && echo "use-self-stub: ok" || echo "use-self-stub: FAILED"
exit $fail
