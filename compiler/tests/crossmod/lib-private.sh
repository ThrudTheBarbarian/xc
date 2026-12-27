#!/bin/bash
# lib-private.sh — a library built with `--private <dir>` keeps the
# declarations of the files under <dir> to itself, as it keeps the standard-
# library files it uses privately (#1674): its clients see them only where its
# API names them (#1728).
#
#   libPvLib (pvlib.xc) uses the Token and Node of pvpriv/, built with
#   --private pvpriv, behind PvCount.count. Its clients:
#
#   pvown     has a Token and a Node of its own: not redefinitions, and each
#             side uses its own classes.
#   pvnoimp   names the library's Token: refused, the error saying Token is
#             private to libPvLib.
#
# Each is a matrix (xcc and xcc-xc for each half): the libraries are compared
# byte for byte, and the programs run.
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

WANT='own 210, library 16'
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
matrix() {  # <target> <lib extension, with its dot, or nothing> <exe suffix> <runner>
    local arch=$1 lx=$2 ext=$3 run=$4 L A got
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -I "$T/pvpriv" --private "$T/pvpriv" \
              -o "libPvLib$lx" "$T/pvlib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build libPvLib"; sed 's/^/        /' "$d.err" | head -4; return; }
        strings "$d/libPvLib"* 2>/dev/null | grep -q '"Token":"<private>"' \
            || bad "$arch: $L's libPvLib does not mark Token private"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: xcc's and xcc-xc's libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "pvown$ext" "$T/pvown.xc" ) 2>"$d/own.err" \
                || { bad "$arch lib=$L app=$A: pvown did not build"; sed 's/^/        /' "$d/own.err" | head -4; continue; }
            got=$($run "$d" "pvown$ext" 2>&1)
            [ "$got" = "$WANT" ] || { bad "$arch lib=$L app=$A, pvown:"; echo "$got" | sed 's/^/        /'; }
            if ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "pvnoimp$ext" "$T/pvnoimp.xc" ) >"$d/noimp.err" 2>&1; then
                bad "$arch lib=$L app=$A: pvnoimp built, but it names the library's private Token"
            else
                sed 's/\x1b\[[0-9;]*m//g' "$d/noimp.err" | grep -q "Token is private to libPvLib" \
                    || { bad "$arch lib=$L app=$A: pvnoimp is refused without saying Token is private"; sed 's/^/        /' "$d/noimp.err" | head -3; }
            fi
        done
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
        matrix arm64 .dylib "" run_native
        [ $fail = $before ] && echo "PASS  arm64: a library's private files stay out of its clients' scope" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-libprivate-$$
    matrix x86_64 .so "" run_x86
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a library's private files stay out of its clients' scope (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 .dll .exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a library's private files stay out of its clients' scope (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 "" "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: a library's private files stay out of its clients' scope"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "lib-private: all passed" || echo "lib-private: $fail failed"
[ $fail = 0 ]
