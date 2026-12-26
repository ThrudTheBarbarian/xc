#!/bin/bash
# byvalue-lib.sh — a library's methods called on an instance a client holds
# by value (#1942). Inside the library Counter is reached only through
# pointers, so its methods retained `self` on entry; an instance held by value
# has no header, and the retain read the client's word below it. Here that
# word has its two top bits set, which sent the retain round a loop for
# ever. A library's methods now never retain `self`, as any method with a
# receiver held by value in its own module.
#
# libByvLib (byvlib.xc) built with each compiler, byvclient.xc with each,
# every pair run, each under a time limit (the old failure was a hang):
#
#   arm64   built and run here (macOS arm64 host)
#   x86_64  run on $XTC_X86_HOST / $XTC_LINUX_HOST
#   win64   run under wine
#   wasm32  run under node
#
#   bash tests/crossmod/byvalue-lib.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
export WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}"
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
XCCS=${XCCS:-"xcc xcc-xc"}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"

WANT='a.tail c0000000 a.n 0 b.n 2 h.n 2'
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
limit() { perl -e 'alarm 60; exec @ARGV' "$@"; }

matrix() {  # <target> <lib extension, with its dot, or nothing> <exe suffix> <runner>
    local arch=$1 lx=$2 ext=$3 run=$4 L A got
    for L in $XCCS; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "libByvLib$lx" "$T/byvlib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build libByvLib"; sed 's/^/        /' "$d.err" | head -4; return; }
    done
    for L in $XCCS; do
        for A in $XCCS; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "byvclient$ext" "$T/byvclient.xc" ) 2>"$d/err" \
                || { bad "$arch lib=$L app=$A: byvclient did not build"; sed 's/^/        /' "$d/err" | head -4; continue; }
            got=$($run "$d" "byvclient$ext" 2>&1)
            [ "$got" = "$WANT" ] || { bad "$arch lib=$L app=$A:"; echo "${got:-(no output: hung or crashed)}" | sed 's/^/        /' | head -3; }
        done
    done
}

run_native() { ( cd "$1" && limit "./$2" ); }
run_node()   { ( cd "$1" && limit node "${2%.js}.js" ); }
run_wine()   { ( cd "$1" && WINEDEBUG=-all limit wine "./$2" 2>/dev/null | tr -d '\r' ); }
run_x86() {
    ssh "$HOST" "rm -rf $RD && mkdir -p $RD" </dev/null
    scp -q "$1/$2" $(ls "$1"/*.so 2>/dev/null) "$(rowlib x86_64)" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. timeout 60 ./$2" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        matrix arm64 .dylib "" run_native
        [ $fail = $before ] && echo "PASS  arm64: a library's class held by value" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-byvalue-lib-$$
    matrix x86_64 .so "" run_x86
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a library's class held by value (run on the x86-64 host)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 .dll .exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a library's class held by value (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 "" "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: a library's class held by value"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "byvalue-lib: all passed" || echo "byvalue-lib: $fail failed"
[ $fail = 0 ]
