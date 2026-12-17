#!/bin/bash
# std-provided.sh — a library provides the standard-library classes it carries,
# so a program that links it compiles no copy of them (#1695), on every target
# this host can run.
#
#   bash tests/crossmod/std-provided.sh
#
# libSpLib (splib.xc) carries Deflate.xc and Plugin.xc. Its programs use the
# same classes:
#
#   spdeflate  deflates itself first, then through the library, then itself
#              again, and imports Deflate.xc ABOVE the library. Before, it
#              compiled its own CoderDeflate over the library's vtable: its
#              deflate filled its own static tables and the library's
#              _compress, reached through that vtable, read the library's
#              empty ones and crashed.
#   spplugin   the library deflates first, then the program; and Plugin's
#              registry is one, seen from either side (its error was two).
#
# Each is a compiler MATRIX (xcc, xcc-xc for each half): the two compilers'
# libraries and programs are compared byte for byte, and the programs run.
# The library names what it provides, and the program has no CoderDeflate
# code of its own.
#
#   arm64   built and run here (macOS arm64 host)
#   x86_64  run on $XTC_X86_HOST / $XTC_LINUX_HOST
#   win64   run under wine
#   wasm32  run under node (no Plugin: it loads plugins asynchronously there)
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
export WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}"
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
# win64 refuses a program that links an xc library until it shares one
# runtime with it (#1642); this test checks the library's classes, so it lets
# them through, as stdstate.sh does.
export XCC_INTERNAL_TEST_WIN64_TWO_RUNTIMES=1
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"

WANT_DEFLATE='deflate: program 221, library 221, program again 124'
WANT_PLUGIN=$'deflate: library 221, program 221\nthe library\'s plugin error, seen by the program: 1\nthe program\'s plugin error, seen by the library: 1'
WANT_PLUGIN_WASM='deflate: library 221, program 221'

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
# The program's own CoderDeflate methods, by symbol: Mach-O and ELF images
# (nm reads no symbols from the win64 and wasm32 ones, so it finds none there).
owncopy() {  # <file>
    nm "$1" 2>/dev/null | awk '$2 ~ /^[tT]$/ && $3 ~ /CoderDeflate\$/' | head -3
}
matrix() {  # <target> <libfile> <exe suffix> <runner> <want deflate> <want plugin>
    local arch=$1 lib=$2 ext=$3 run=$4 wantd=$5 wantp=$6 L A p got
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "$lib" "$T/splib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build the library"; sed 's/^/        /' "$d.err"; continue; }
        strings "$d/$lib"* 2>/dev/null | grep -q '"provides":\[[^]]*"Deflate.xc"' \
            || bad "$arch: $L's library does not say it provides Deflate.xc"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: the two compilers' libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            for p in spdeflate spplugin; do
                ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "$p$ext" "$T/$p.xc" ) 2>"$d/$p.err" \
                    || { bad "$arch lib=$L app=$A: $p did not build"; sed 's/^/        /' "$d/$p.err"; continue; }
                [ -n "$(owncopy "$d/$p$ext")" ] && bad "$arch lib=$L app=$A: $p has CoderDeflate code of its own"
                got=$($run "$d" "$p$ext" 2>&1)
                local want=$wantd; [ $p = spplugin ] && want=$wantp
                [ "$got" = "$want" ] || { bad "$arch lib=$L app=$A, $p:"; echo "$got" | sed 's/^/        /'; }
            done
        done
        # (wasm32 writes <prog>.js, .wasm and .html, not <prog> itself.)
        samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" \
            $(cd "$TMP/$arch/$L-xcc" && ls spdeflate$ext spdeflate.* spplugin$ext spplugin.* 2>/dev/null | grep -v '\.err$') \
            || bad "$arch lib=$L: the two compilers' programs differ"
    done
}

run_native() { ( cd "$1" && "./$2" ); }
run_node()   { ( cd "$1" && node "${2%.js}.js" ); }
run_wine()   { ( cd "$1" && WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }
run_x86() {
    ssh "$HOST" "rm -rf $RD && mkdir -p $RD" </dev/null
    scp -q "$1/$2" $(ls "$1"/*.so 2>/dev/null) "$(rowlib x86_64)" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. ./$2" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        matrix arm64 libSpLib.dylib "" run_native "$WANT_DEFLATE" "$WANT_PLUGIN"
        [ $fail = $before ] && echo "PASS  arm64: a program uses the library's standard-library classes" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-stdprov-$$
    matrix x86_64 libSpLib.so "" run_x86 "$WANT_DEFLATE" "$WANT_PLUGIN"
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a program uses the library's standard-library classes (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 libSpLib.dll .exe run_wine "$WANT_DEFLATE" "$WANT_PLUGIN"
    [ $fail = $before ] && echo "PASS  win64: a program uses the library's standard-library classes (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 libSpLib "" run_node "$WANT_DEFLATE" "$WANT_PLUGIN_WASM"
    [ $fail = $before ] && echo "PASS  wasm32: a program uses the library's standard-library classes"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "std-provided: all passed" || echo "std-provided: $fail failed"
[ $fail = 0 ]
