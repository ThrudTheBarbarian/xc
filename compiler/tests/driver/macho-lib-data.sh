#!/bin/bash
# macho-lib-data.sh — a macOS library whose global data passes what its code
# reaches is refused (#1780). Its code reaches its data with adrp, within 4 GB,
# so the data stays under 3.75 GB, as on arm64 Linux (#1519). Five 900 MB
# arrays (none 1 GiB, so none reserved at start-up) are 4.5 GB: the zero-fill
# size wrapped at 32 bits and the library was written with its globals
# overlapping. Three of them, 2.7 GB, build, and a client reads the last one,
# more than 2 GB from the code: its adrp page delta went negative (#1780).
#
#   bash tests/driver/macho-lib-data.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
[ "$(uname -s)" = Darwin ] || { echo "macho-lib-data: skipped (not macOS)"; exit 0; }
REF=bin/osx/xcc; XC=${XC:-bin/osx/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
gen() {
    local n=$1 i
    for i in $(seq 1 "$n"); do echo "u8 a$i[900000000];"; done
    echo "u64 after[4];"
    echo "u64 wide(u64 v) { a1[0] = (u8)1; a$n[899999999] = (u8)3; after[3] = v; return (u64)a1[0] + (u64)a$n[899999999] + after[3]; }"
}
gen 5 > "$W/Wide.xc"
gen 3 > "$W/Fits.xc"
printf '#import "Stdio.xc"\n#import <Fits>\ni32 main(void)\n{\n    Stdio.printf("%%llu\\n", wide((u64)5));\n    return 0;\n}\n' > "$W/client.xc"
want="arm64 code reaches its data within 4 GB, so it must stay under 3.75 GB"
fail=0
for c in "$REF" "$XC"; do
    [ -x "$c" ] || continue
    "$c" -q -O2 -H . --emit-lib -o "$W/libWide.dylib" "$W/Wide.xc" > "$W/out" 2>&1
    rc=$?
    if [ $rc = 0 ] || ! grep -qF "$want" "$W/out"; then
        echo "FAIL $c: a 4.5 GB library: want the refusal, got status $rc:"; head -3 "$W/out"; fail=1
    fi
    rm -rf "$W/fits"; mkdir -p "$W/fits"
    if ! "$c" -q -O2 -H . --emit-lib -o "$W/fits/libFits.dylib" "$W/Fits.xc" > "$W/out" 2>&1; then
        echo "FAIL $c: a 2.7 GB library does not build:"; head -3 "$W/out"; fail=1; continue
    fi
    if "$XC" -q -O2 -H . -L "$W/fits" -o "$W/fits/client" "$W/client.xc" > "$W/out" 2>&1; then
        got=$(cd "$W/fits" && DYLD_LIBRARY_PATH=. ./client 2>&1)
        [ "$got" = 9 ] || { echo "FAIL $c: the 2.7 GB library's client printed '$got', want 9"; fail=1; }
    else
        echo "macho-lib-data: no client run for $c's library (no libRuntime here)"
    fi
done
[ $fail = 0 ] && echo "macho-lib-data: ok"
exit $fail
