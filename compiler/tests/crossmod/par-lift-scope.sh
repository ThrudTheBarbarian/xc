#!/bin/bash
# par-lift-scope.sh — a loop --par-style=auto lifts in a program that links a
# library sees the par runtime, even when the library's API names one of its
# classes and keeps the rest to itself (#1823).
#
#   bash tests/crossmod/par-lift-scope.sh
#
# libParHookLib (ParHookLib.xc) imports Par.xc; its class Hook takes a
# ParChunk*, and its global gHook is public, so a program sees ParChunk but
# not Par. parscope.xc lifts two loops of its own and never names Par.
# Before, the parser took ParChunk alone for the runtime being in scope, did
# not import Par.xc, and the lifted loop's Par was undefined: "Par is in
# Par.xc, which libParHookLib uses privately; #import "Par.xc" to use it here".
#
# Each target is a compiler matrix (xcc, xcc-xc for each half): the two
# compilers' libraries and programs are compared byte for byte, and the
# programs run.
#
#   wasm32  run under node (the library provides Par.xc itself there)
#   arm64   built and run here (macOS arm64 host); libRuntime carries Par.xc
#   win64   run under wine; libRuntime carries Par.xc
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
export WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}"
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"

WANT='38246416 4950'

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
matrix() {  # <target> <libfile> <exe suffix> <runner>
    local arch=$1 lib=$2 ext=$3 run=$4 L A got
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "$lib" "$T/ParHookLib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build the library"; sed 's/^/        /' "$d.err"; continue; }
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: the two compilers' libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "parscope$ext" "$T/parscope.xc" ) 2>"$d/err" \
                || { bad "$arch lib=$L app=$A: parscope did not build"; sed 's/^/        /' "$d/err" | head -4; continue; }
            got=$($run "$d" "parscope$ext" 2>&1)
            [ "$got" = "$WANT" ] || { bad "$arch lib=$L app=$A:"; echo "$got" | sed 's/^/        /'; }
        done
        # (wasm32 writes <prog>.js, .wasm and .html, not <prog> itself.)
        samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" \
            $(cd "$TMP/$arch/$L-xcc" && ls parscope$ext parscope.* 2>/dev/null) \
            || bad "$arch lib=$L: the two compilers' programs differ"
    done
}

run_native() { ( cd "$1" && "./$2" ); }
run_node()   { ( cd "$1" && node "${2%.js}.js" ); }
run_wine()   { ( cd "$1" && WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 libParHookLib "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: a lifted loop sees the par runtime"
else
    echo "SKIP  wasm32: no node"
fi

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        matrix arm64 libParHookLib.dylib "" run_native
        [ $fail = $before ] && echo "PASS  arm64: a lifted loop sees the par runtime" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 libParHookLib.dll .exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a lifted loop sees the par runtime (under wine)"
else
    echo "SKIP  win64: no wine"
fi

[ $fail = 0 ] && echo "par-lift-scope: all passed" || echo "par-lift-scope: $fail failed"
[ $fail = 0 ]
