#!/bin/bash
# std-statics.sh — a standard-library class's static ivars are one per process
# across a library boundary (#1695), on every target this host can run.
#
#   bash tests/crossmod/std-statics.sh
#
# A library and its client both compile the prelude, and a program binds the
# library's copy of its state. A class's static ivars (`static u32 _n;`, each
# a `__sivar_<Class>_<ivar>` global) were not part of that state: each image
# kept its own, so a class's methods on one side never saw what the other's
# had stored. CoderDeflate's static tables were empty in a library its client
# had filled, and the program crashed.
#
# The test's copy of the standard library appends SsTally, a class with a
# static counter, to the prelude's Map.xc. libStLib (stlib.xc) bumps it, and
# stclient.xc bumps it before and after the library: 1 2 3. A compiler MATRIX
# (xcc, xcc-xc for each half), compared byte for byte, and run.
#
#   arm64   built and run here (macOS arm64 host)
#   x86_64  run on $XTC_X86_HOST / $XTC_LINUX_HOST
#   win64   run under wine
#   wasm32  run under node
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

# The standard library with SsTally in the prelude.
H="$TMP/home"
mkdir -p "$H"
cp -R "$ROOT/support" "$H/support"
mkdir -p "$H/support/crypto" && cp -R "$ROOT/../frameworks/crypto/lib" "$H/support/crypto/lib"
cat >> "$H/support/generic/lib/Map.xc" <<'XC'

// std-statics.sh: a class with a static ivar, in a file every image compiles.
class SsTally
    {
    static u32 _n;
    static u32 bump(void) { _n = _n + (u32)1; return _n; }
    }
XC

# A program that links an xc library shares its runtime (#1642), so each
# library-sharing row needs its libRuntime in this home too: the tree's, or
# one row-home.sh builds when the tree has only the host's row (a gate tree).
# A row this host cannot build is skipped, saying so.
rowhere() {  # <arch>: put the row's libRuntime in $H; fails if it cannot be built
    local re row ext src
    re=$(_row_of "$1"); [ -n "$re" ] || return 0
    row=${re% *}; ext=${re#* }
    [ -f "$H/support/runtime-lib/$row/libRuntime.$ext" ] && return 0
    rowok "$1" || return 1
    src=$(rowlib "$1")
    mkdir -p "$H/support/runtime-lib/$row" && cp "$src" "$H/support/runtime-lib/$row/"
}
norow() { echo "SKIP  $1: this host cannot build the row's libRuntime (a program that links an xc library shares it)"; }

WANT='tally: 1 2 3'
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
matrix() {  # <target> <libfile> <program> <runner>
    local arch=$1 lib=$2 prog=$3 run=$4 L A got
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$H" -q -o "$lib" "$T/stlib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build the library"; sed 's/^/        /' "$d.err"; }
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: the two compilers' libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/" 2>/dev/null
            ( cd "$d" && "$BIN/$A" -A "$arch" -H "$H" -q -L . -o "$prog" "$T/stclient.xc" ) 2>"$d/err" \
                || { bad "$arch lib=$L app=$A: stclient did not build"; sed 's/^/        /' "$d/err"; continue; }
            got=$($run "$d" "$prog" 2>&1)
            [ "$got" = "$WANT" ] || { bad "$arch lib=$L app=$A:"; echo "$got" | sed 's/^/        /'; }
        done
        # (wasm32 writes <prog>.js, .wasm and .html, not <prog> itself.)
        samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" $(cd "$TMP/$arch/$L-xcc" && ls "$prog" "$prog".* 2>/dev/null) \
            || bad "$arch lib=$L: the two compilers' programs differ"
    done
}

run_native() { ( cd "$1" && "./$2" ); }
run_node()   { ( cd "$1" && node "${2%.js}.js" ); }
run_wine()   { ( cd "$1" && WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }
run_x86() {
    ssh "$HOST" "rm -rf $RD && mkdir -p $RD" </dev/null
    scp -q "$1/$2" $(ls "$1"/*.so 2>/dev/null) "$H/support/runtime-lib/x86_64-linux/libRuntime.so" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. ./$2" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        if ! rowhere arm64; then norow arm64; else
        matrix arm64 libStLib.dylib stclient run_native
        [ $fail = $before ] && echo "PASS  arm64: a static ivar is one per process across a library"
        fi ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ! rowhere x86_64; then
    norow x86_64
elif [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-ststatics-$$
    matrix x86_64 libStLib.so stclient run_x86
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a static ivar is one per process across a library (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if ! command -v wine >/dev/null 2>&1; then
    echo "SKIP  win64: no wine"
elif ! rowhere win64; then
    norow win64
else
    matrix win64 libStLib.dll stclient.exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a static ivar is one per process across a library (under wine)"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 libStLib stclient run_node
    [ $fail = $before ] && echo "PASS  wasm32: a static ivar is one per process across a library"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "std-statics: all passed" || echo "std-statics: $fail failed"
[ $fail = 0 ]
