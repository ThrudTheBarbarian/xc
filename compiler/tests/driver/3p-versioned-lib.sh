#!/bin/bash
# 3p-versioned-lib.sh — a third-party library installed under its ABI version,
# lib<Name>-<major>-<minor>.<ext>, is found by #import <Name> when there is no
# unversioned file, the highest version in the directory winning, and the
# program asks the loader for that versioned name. An unversioned file, when
# there is one, still comes first. A program built against one ABI is so
# refused by a library of another, where an unversioned name answered for
# every version (libtls 1.1).
#
#   bash tests/driver/3p-versioned-lib.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ARCH=arm64; EXT=dylib; names() { otool -L "$1"; } ;;
    Linux-x86_64) ARCH=x86_64; EXT=so; names() { readelf -d "$1"; } ;;
    Linux-aarch64) ARCH=linux-arm64; EXT=so; names() { readelf -d "$1"; } ;;
    *) echo "3p-versioned-lib: skipped (no host row)"; exit 0 ;;
esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
# The win64 row's libRuntime.dll, which a program that links an xc DLL shares
# (#1642): this tree's, or one built for the test (tests/crossmod/row-home.sh).
ROOT=$(pwd); BIN=$(cd "$(dirname "$XC")" && pwd); TMP=$W
. tests/crossmod/row-home.sh
D="$W/3p/ver/$ARCH"; mkdir -p "$D"
lib() { # lib <file> <value>
    printf 'class Ver : Object\n    {\n    static i32 v(void) { return %s; }\n    }\n' "$2" > "$W/ver$2.xc"
    "$XC" -q --emit-lib -o "$1" "$W/ver$2.xc" > "$W/lib$2.log" 2>&1 \
        || { echo "FAIL 3p-versioned-lib: the library does not build"; head -3 "$W/lib$2.log"; exit 1; }
}
lib "$D/libver-1-1.$EXT" 11
lib "$D/libver-1-2.$EXT" 12
printf '#import <ver>\n#import "Stdio.xc"\ni32 main(void) { Stdio.printf("%%d\\n", Ver.v()); return 0; }\n' > "$W/main.xc"
fail=0
XCC_3P="$W/3p" "$XC" -q -o "$W/a" "$W/main.xc" > "$W/a.log" 2>&1 \
    || { echo "FAIL 3p-versioned-lib: the program does not build"; head -3 "$W/a.log"; exit 1; }
out=$("$W/a" 2>&1); [ "$out" = 12 ] || { echo "FAIL 3p-versioned-lib: printed '$out', want 12 (the highest version)"; fail=1; }
names "$W/a" | grep -q "libver-1-2" || { echo "FAIL 3p-versioned-lib: the program does not ask for libver-1-2"; fail=1; }
# An unversioned file beside them comes first.
lib "$D/libver.$EXT" 5
XCC_3P="$W/3p" "$XC" -q -o "$W/b" "$W/main.xc" > "$W/b.log" 2>&1 \
    || { echo "FAIL 3p-versioned-lib: the program does not build with libver.$EXT"; head -3 "$W/b.log"; exit 1; }
out=$("$W/b" 2>&1); [ "$out" = 5 ] || { echo "FAIL 3p-versioned-lib: printed '$out', want 5 (the unversioned file)"; fail=1; }
# win64: the import names the versioned DLL.
mkdir -p "$W/3p/ver/win64"
printf 'class Ver : Object\n    {\n    static i32 v(void) { return 12; }\n    }\n' > "$W/verw.xc"
if "$XC" -q -A win64 -H "$(homefor win64)" --emit-lib -o "$W/3p/ver/win64/libver-1-2.dll" "$W/verw.xc" > "$W/w.log" 2>&1; then
    XCC_3P="$W/3p" "$XC" -q -A win64 -H "$(homefor win64)" -o "$W/w.exe" "$W/main.xc" > "$W/w2.log" 2>&1 \
        || { echo "FAIL 3p-versioned-lib: the win64 program does not build"; head -3 "$W/w2.log"; fail=1; }
    [ -f "$W/w.exe" ] && { grep -aq "libver-1-2.dll" "$W/w.exe" || { echo "FAIL 3p-versioned-lib: the win64 program does not import libver-1-2.dll"; fail=1; }; }
fi
[ $fail = 0 ] && echo "3p-versioned-lib: ok" || exit 1
