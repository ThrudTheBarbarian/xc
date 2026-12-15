#!/bin/bash
# class-abi.sh — the class layout a library and its clients share (#1572).
# A library built with --emit-lib defines __xcc_class_abi_<generation>_<id>,
# its id its name as built (libFoo.dylib: Foo), and records the id in its
# interface; a program that imports it holds that symbol's address, so the
# loader refuses a library of another layout, or another library put in its
# place, by name. A library whose interface names no layout is refused when
# the program is built.
#
#   bash tests/driver/class-abi.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) EXT=dylib; defs() { nm -gU "$1"; }; undefs() { nm -u "$1"; } ;;
    Linux-x86_64|Linux-aarch64) EXT=so; defs() { nm -D --defined-only "$1"; }; undefs() { nm -D --undefined-only "$1"; } ;;
    *) echo "class-abi: skipped (no host row)"; exit 0 ;;
esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
mkdir -p "$W/lib" "$W/other" "$W/noid"
printf 'class Foo : Object\n    {\n    static i32 v(void) { return 3; }\n    }\n' > "$W/foo.xc"
printf '#import <Foo>\n#import "Stdio.xc"\ni32 main(void) { Stdio.printf("%%d\\n", Foo.v()); return 0; }\n' > "$W/main.xc"
fail=0
"$XC" -q --emit-lib -o "$W/lib/libFoo.$EXT" "$W/foo.xc" > "$W/l.log" 2>&1 \
    || { echo "FAIL class-abi: the library does not build"; head -3 "$W/l.log"; exit 1; }
defs "$W/lib/libFoo.$EXT" | grep -q "__xcc_class_abi_2_Foo" \
    || { echo "FAIL class-abi: libFoo defines no __xcc_class_abi_2_Foo"; fail=1; }
"$XC" -q -L "$W/lib" -o "$W/a" "$W/main.xc" > "$W/a.log" 2>&1 \
    || { echo "FAIL class-abi: the program does not build"; head -3 "$W/a.log"; exit 1; }
undefs "$W/a" | grep -q "__xcc_class_abi_2_Foo" \
    || { echo "FAIL class-abi: the program does not ask for __xcc_class_abi_2_Foo"; fail=1; }
out=$("$W/a" 2>&1); [ "$out" = 3 ] || { echo "FAIL class-abi: printed '$out', want 3"; fail=1; }
# Another library in libFoo's place (built as libBar, so its id is Bar): refused at load.
"$XC" -q --emit-lib -o "$W/other/libBar.$EXT" "$W/foo.xc" > "$W/o.log" 2>&1 \
    || { echo "FAIL class-abi: libBar does not build"; head -3 "$W/o.log"; exit 1; }
cp "$W/other/libBar.$EXT" "$W/lib/libFoo.$EXT.new" && mv -f "$W/lib/libFoo.$EXT.new" "$W/lib/libFoo.$EXT"
if out=$("$W/a" 2>&1); then
    echo "FAIL class-abi: the program ran on another library: '$out'"; fail=1
else
    echo "$out" | grep -q "__xcc_class_abi_2_Foo" \
        || { echo "FAIL class-abi: refused without naming the symbol: $(echo "$out" | head -1)"; fail=1; }
fi
# A library whose interface names no layout (its name gives no id): refused at build.
"$XC" -q --emit-lib -o "$W/noid/lib.$EXT" "$W/foo.xc" > "$W/n.log" 2>&1
cp "$W/noid/lib.$EXT" "$W/noid/libFoo.$EXT"
if "$XC" -q -L "$W/noid" -o "$W/b" "$W/main.xc" > "$W/b.log" 2>&1; then
    echo "FAIL class-abi: a program built against a library that names no layout"; fail=1
else
    grep -q "names no class layout" "$W/b.log" \
        || { echo "FAIL class-abi: refused for another reason: $(head -1 "$W/b.log")"; fail=1; }
fi
# win64: the program imports the symbol from the DLL.
mkdir -p "$W/w"
if "$XC" -q -A win64 --emit-lib -o "$W/w/libFoo.dll" "$W/foo.xc" > "$W/w.log" 2>&1; then
    "$XC" -q -A win64 -L "$W/w" -o "$W/w/a.exe" "$W/main.xc" > "$W/w2.log" 2>&1 \
        || { echo "FAIL class-abi: the win64 program does not build"; head -3 "$W/w2.log"; fail=1; }
    [ -f "$W/w/a.exe" ] && { grep -aq "__xcc_class_abi_2_Foo" "$W/w/a.exe" \
        || { echo "FAIL class-abi: the win64 program does not import __xcc_class_abi_2_Foo"; fail=1; }; }
fi
[ $fail = 0 ] && echo "class-abi: ok" || exit 1
