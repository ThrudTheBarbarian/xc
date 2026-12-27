#!/bin/bash
# xcparser.sh — libXcParser (#1728), on every target this host can run: the
# library built as the Makefile builds it, and client.xc built against it and
# run, printing client.expected. The client has a Token and a Node of its own,
# which the library's private ones must leave alone.
#
#   bash tests/xcparser/xcparser.sh
#
#   arm64         built and run here (macOS arm64 host); the library built by
#                 xcc and xcc-xc is the same file, and each builds the client
#   x86_64        run on $XTC_X86_HOST / $XTC_LINUX_HOST
#   arm64-linux   run on $XTC_LINUX_ARM64_HOST
#   win64         run under wine
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
export WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}"
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/xcparser"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$ROOT/tests/crossmod/row-home.sh"

# As the Makefile's XCPARSER_FLAGS.
FLAGS=""
for d in selfhost/xcparser/internal selfhost/lexer selfhost/defs selfhost/preproc selfhost/parser selfhost/sema; do
    FLAGS="$FLAGS -I $ROOT/$d --private $ROOT/$d"
done

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }

lib() {  # <compiler> <target> <dir> <file>
    ( cd "$3" && "$BIN/$1" -q -O2 -A "$2" -H "$(homefor "$2")" $FLAGS --emit-lib \
          -o "$4" "$ROOT/selfhost/xcparser/XcParser.xc" ) 2>"$3/lib.err"
}
target() {  # <target> <lib file> <exe suffix> <runner> [compilers to build the client]
    local arch=$1 lf=$2 ext=$3 run=$4 A got d
    shift 4
    d="$TMP/$arch"; mkdir -p "$d"
    lib xcc-xc "$arch" "$d" "$lf" || { bad "$arch: libXcParser did not build"; sed 's/^/        /' "$d/lib.err" | head -5; return; }
    for A in "$@"; do
        ( cd "$d" && "$BIN/$A" -q -A "$arch" -H "$(homefor "$arch")" -L . -o "client-$A$ext" "$T/client.xc" ) 2>"$d/$A.err" \
            || { bad "$arch app=$A: client did not build"; sed 's/^/        /' "$d/$A.err" | head -5; continue; }
        got=$($run "$d" "client-$A$ext" 2>&1)
        if [ "$got" != "$(cat "$T/client.expected")" ]; then
            bad "$arch app=$A: the client's output differs from client.expected"
            diff <(echo "$got") "$T/client.expected" | head -10 | sed 's/^/        /'
        fi
    done
}

run_native() { ( cd "$1" && DYLD_LIBRARY_PATH=".:$ROOT/support/runtime-lib/arm64-macos" "./$2" ); }
run_wine()   { ( cd "$1" && cp "$(rowlib win64)" . 2>/dev/null; WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }
run_remote() {  # on $HOST, with the row's libRuntime
    ssh "$HOST" "rm -rf $RD && mkdir -p $RD" </dev/null
    scp -q "$1/$2" "$1"/*.so "$(rowlib "$ROW")" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. ./$2" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        target arm64 libXcParser.dylib "" run_native xcc xcc-xc
        mkdir -p "$TMP/ref"
        if lib xcc arm64 "$TMP/ref" libXcParser.dylib; then
            cmp -s "$TMP/ref/libXcParser.dylib" "$TMP/arm64/libXcParser.dylib" \
                || bad "arm64: xcc's and xcc-xc's libXcParser differ"
        else
            bad "arm64: xcc could not build libXcParser"; sed 's/^/        /' "$TMP/ref/lib.err" | head -5
        fi
        [ $fail = $before ] && echo "PASS  arm64: libXcParser and its client" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-xcparser-$$; ROW=x86_64
    target x86_64 libXcParser.so "" run_remote xcc-xc
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: libXcParser and its client (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
HOST=${XTC_LINUX_ARM64_HOST:-}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-xcparser-$$; ROW=arm64-linux
    target arm64-linux libXcParser.so "" run_remote xcc-xc
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  arm64-linux: libXcParser and its client (run on $HOST)"
else
    echo "SKIP  arm64-linux: no arm64 Linux host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    target win64 libXcParser.dll .exe run_wine xcc-xc
    [ $fail = $before ] && echo "PASS  win64: libXcParser and its client (under wine)"
else
    echo "SKIP  win64: no wine"
fi

[ $fail = 0 ] && echo "xcparser: all passed" || echo "xcparser: $fail failed"
[ $fail = 0 ]
