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
# The win64 row's libRuntime.dll, which a program that links an xc DLL shares
# (#1642): this tree's, or one built for the test (tests/crossmod/row-home.sh).
ROOT=$(pwd); BIN=$(cd "$(dirname "$XC")" && pwd); TMP=$W
. tests/crossmod/row-home.sh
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
if "$XC" -q -A win64 -H "$(homefor win64)" --emit-lib -o "$W/w/libFoo.dll" "$W/foo.xc" > "$W/w.log" 2>&1; then
    "$XC" -q -A win64 -H "$(homefor win64)" -L "$W/w" -o "$W/w/a.exe" "$W/main.xc" > "$W/w2.log" 2>&1 \
        || { echo "FAIL class-abi: the win64 program does not build"; head -3 "$W/w2.log"; fail=1; }
    [ -f "$W/w/a.exe" ] && { grep -aq "__xcc_class_abi_2_Foo" "$W/w/a.exe" \
        || { echo "FAIL class-abi: the win64 program does not import __xcc_class_abi_2_Foo"; fail=1; }; }
fi
# wasm32: the library exports the symbol and records its id in the interface
# in the module; the app's loader refuses, before it runs anything, a library
# that does not export the symbol for its name, and the build refuses one whose
# interface names no layout.
if command -v node > /dev/null 2>&1; then
    mkdir -p "$W/wa" "$W/wb" "$W/wn"
    "$XC" -q -A wasm32 --emit-lib -o "$W/wa/libFoo" "$W/foo.xc" > "$W/wa.log" 2>&1 \
        || { echo "FAIL class-abi: the wasm32 library does not build"; head -3 "$W/wa.log"; fail=1; }
    exports() { node -e 'for (const e of WebAssembly.Module.exports(new WebAssembly.Module(require("fs").readFileSync(process.argv[1])))) console.log(e.name)' "$1"; }
    [ -f "$W/wa/libFoo.wasm" ] && { exports "$W/wa/libFoo.wasm" | grep -qx "__xcc_class_abi_2_Foo" \
        || { echo "FAIL class-abi: the wasm32 library exports no __xcc_class_abi_2_Foo"; fail=1; }; }
    if "$XC" -q -A wasm32 -L "$W/wa" -o "$W/wa/a" "$W/main.xc" > "$W/wa2.log" 2>&1; then
        out=$(cd "$W/wa" && node a.js 2>&1); [ "$out" = 3 ] || { echo "FAIL class-abi: wasm32 printed '$out', want 3"; fail=1; }
        # Another library in libFoo's place: the loader refuses it, naming the symbol.
        "$XC" -q -A wasm32 --emit-lib -o "$W/wb/libBar" "$W/foo.xc" > "$W/wb.log" 2>&1 \
            || { echo "FAIL class-abi: the wasm32 libBar does not build"; fail=1; }
        cp "$W/wb/libBar.wasm" "$W/wa/libFoo.wasm"; cp "$W/wb/libBar.json" "$W/wa/libFoo.json"
        if out=$(cd "$W/wa" && node a.js 2>&1); then
            echo "FAIL class-abi: the wasm32 program ran on another library: '$out'"; fail=1
        else
            echo "$out" | grep -q "defines no __xcc_class_abi_2_Foo" \
                || { echo "FAIL class-abi: wasm32 refused without naming the symbol: $(echo "$out" | grep -m1 xcc)"; fail=1; }
        fi
    else
        echo "FAIL class-abi: the wasm32 program does not build"; head -3 "$W/wa2.log"; fail=1
    fi
    # A library built under its versioned name (libFoo-1-1, its id Foo_1_1)
    # and loaded through its plain one, as a third-party library is: the app
    # checks the id the interface records, not one made from the file name.
    # Then through a library that imports it, the app naming only that one:
    # the importing library's .json carries the id.
    mkdir -p "$W/wv"
    "$XC" -q -A wasm32 --emit-lib -o "$W/wv/libFoo-1-1" "$W/foo.xc" > "$W/wv.log" 2>&1 \
        || { echo "FAIL class-abi: the versioned wasm32 library does not build"; head -3 "$W/wv.log"; fail=1; }
    cp "$W/wv/libFoo-1-1.wasm" "$W/wv/libFoo.wasm"; cp "$W/wv/libFoo-1-1.json" "$W/wv/libFoo.json"
    if "$XC" -q -A wasm32 -L "$W/wv" -o "$W/wv/a" "$W/main.xc" > "$W/wv2.log" 2>&1; then
        out=$(cd "$W/wv" && node a.js 2>&1)
        [ "$out" = 3 ] || { echo "FAIL class-abi: wasm32, a versioned library through its plain name: '$out'"; fail=1; }
    else
        echo "FAIL class-abi: the wasm32 program on a versioned library does not build"; head -3 "$W/wv2.log"; fail=1
    fi
    printf '#import <Foo>\nclass Use : Object\n    {\n    static i32 v(void) { return Foo.v() + 4; }\n    }\n' > "$W/use.xc"
    printf '#import <Use>\n#import "Stdio.xc"\ni32 main(void) { Stdio.printf("%%d\\n", Use.v()); return 0; }\n' > "$W/main2.xc"
    if "$XC" -q -A wasm32 --emit-lib -L "$W/wv" -o "$W/wv/libUse" "$W/use.xc" > "$W/wv3.log" 2>&1 \
       && "$XC" -q -A wasm32 -L "$W/wv" -o "$W/wv/b" "$W/main2.xc" > "$W/wv4.log" 2>&1; then
        out=$(cd "$W/wv" && node b.js 2>&1)
        [ "$out" = 7 ] || { echo "FAIL class-abi: wasm32, a versioned library through an importing one: '$out'"; fail=1; }
    else
        echo "FAIL class-abi: the wasm32 importing library or its program does not build"; cat "$W/wv3.log" "$W/wv4.log" | head -3; fail=1
    fi
    # A library that calls a plugin protocol's member (no class of its own
    # provides it, so the library imports it from the protocol's namespace,
    # as libUXKit does UXPartPlugin's), its program naming no such protocol:
    # the program loads, and the call before Fence.bind() named a plugin is
    # refused by the loader's late-bound slot.
    mkdir -p "$W/wp"
    printf 'protocol Fence\n    {\n    static void note(i32 v);\n    }\nclass Plib : Object\n    {\n    static i32 v(void) { return 3; }\n    static void ping(void) { Fence.note(1); }\n    }\n' > "$W/plib.xc"
    printf '#import <Plib>\n#import "Stdio.xc"\ni32 main(i32 argc, u8** argv)\n{\n    Stdio.printf("%%d\\n", Plib.v());\n    if (argc > 1) Plib.ping();\n    return 0;\n}\n' > "$W/main3.xc"
    if "$XC" -q -A wasm32 --emit-lib -o "$W/wp/libPlib" "$W/plib.xc" > "$W/wp.log" 2>&1 \
       && "$XC" -q -A wasm32 -L "$W/wp" -o "$W/wp/a" "$W/main3.xc" > "$W/wp2.log" 2>&1; then
        out=$(cd "$W/wp" && node a.js 2>&1)
        [ "$out" = 3 ] || { echo "FAIL class-abi: wasm32, a library that calls a plugin protocol: '$(echo "$out" | grep -m1 -i 'error' || echo "$out")'"; fail=1; }
        out=$(cd "$W/wp" && node a.js ping 2>&1)
        echo "$out" | grep -q "Fence.note was called before Fence.bind()" \
            || { echo "FAIL class-abi: wasm32, a library's unbound plugin call: '$(echo "$out" | grep -m1 -i 'error')'"; fail=1; }
    else
        echo "FAIL class-abi: the wasm32 plugin-protocol library or its program does not build"; cat "$W/wp.log" "$W/wp2.log" | head -3; fail=1
    fi
    # A library whose interface names no layout: refused at build.
    "$XC" -q -A wasm32 --emit-lib -o "$W/wn/lib" "$W/foo.xc" > "$W/wn.log" 2>&1
    cp "$W/wn/lib.wasm" "$W/wn/libFoo.wasm" 2>/dev/null; cp "$W/wn/lib.json" "$W/wn/libFoo.json" 2>/dev/null
    if "$XC" -q -A wasm32 -L "$W/wn" -o "$W/wn/a" "$W/main.xc" > "$W/wn2.log" 2>&1; then
        echo "FAIL class-abi: a wasm32 program built against a library that names no layout"; fail=1
    else
        grep -q "names no class layout" "$W/wn2.log" \
            || { echo "FAIL class-abi: wasm32 refused for another reason: $(head -1 "$W/wn2.log")"; fail=1; }
    fi
fi
[ $fail = 0 ] && echo "class-abi: ok" || exit 1
