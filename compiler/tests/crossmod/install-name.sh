#!/bin/bash
# install-name.sh — a program asks for a library by the versioned name the
# library carries, not the name it found it under (#1699), on every target
# this host can build for.
#
#   bash tests/crossmod/install-name.sh
#
# A library is installed under its versioned name (libInLib-1-1.<ext>), with
# libInLib.<ext> a link to it, as #1577 installs UXKit. A program built
# against the link asked for libInLib.<ext> and stopped loading wherever the
# versioned library was the only one present. It must record the library's
# own name: its install name (Mach-O LC_ID_DYLIB), its DT_SONAME (ELF), or the
# name its export directory gives it (PE). Both compilers.
#
#   arm64        recorded, and run with only the versioned library present
#   x86_64       recorded, and run on $XTC_X86_HOST / $XTC_LINUX_HOST so
#   arm64-linux  recorded
#   android      recorded
#   win64        recorded, and run under wine so
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
export WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}"
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
# win64 refuses a program that links an xc library until it shares one
# runtime with it (#1642); this test checks the name it imports the library
# by, so it lets them through, as stdstate.sh does.
export XCC_INTERNAL_TEST_WIN64_TWO_RUNTIMES=1
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
x86ok=
[ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null && x86ok=1

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
# The names a program records for its libraries: otool on Mach-O, the image's
# strings (its dynamic string table, its import directory) on ELF and PE.
asks() {  # <program> <name>
    if [ "${2##*.}" = dylib ]; then otool -L "$1" | grep -q "@rpath/$2 "
    else strings "$1" | grep -qx "$2"; fi
}
row() {  # <target> <ext> <program> <runner or ->
    local a=$1 ext=$2 prog=$3 run=$4 C d got
    for C in xcc xcc-xc; do
        d="$TMP/$a-$C"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$C" --emit-lib -A "$a" -H "$(homefor "$a")" -q -o "libInLib-1-1.$ext" "$T/inlib.xc" ) 2>"$d/err1" \
            || { bad "$a $C could not build the library"; sed 's/^/        /' "$d/err1"; continue; }
        ln -s "libInLib-1-1.$ext" "$d/libInLib.$ext"
        ( cd "$d" && "$BIN/$C" -A "$a" -H "$(homefor "$a")" -q -L . -o "$prog" "$T/inclient.xc" ) 2>"$d/err2" \
            || { bad "$a $C: inclient did not build"; sed 's/^/        /' "$d/err2"; continue; }
        asks "$d/$prog" "libInLib-1-1.$ext" || bad "$a $C: the program does not ask for libInLib-1-1.$ext"
        asks "$d/$prog" "libInLib.$ext" && bad "$a $C: the program asks for the link's name, libInLib.$ext"
        rm "$d/libInLib.$ext"
        [ "$run" = - ] && continue
        got=$($run "$d" "$prog" 2>&1)
        [ "$got" = "answer 42" ] || { bad "$a $C: with only the versioned library present:"; echo "$got" | sed 's/^/        /'; }
    done
}
run_native() { ( cd "$1" && "./$2" ); }
run_wine()   { ( cd "$1" && WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }
run_x86() {
    ssh "$HOST" "rm -rf $RD && mkdir -p $RD" </dev/null
    scp -q "$1/$2" "$1"/*.so "$(rowlib x86_64)" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. ./$2" </dev/null
}

case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) row arm64 dylib inclient run_native ;;
    *) echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac
RD=/tmp/xc-instname-$$
if [ -n "$x86ok" ]; then row x86_64 so inclient run_x86; ssh "$HOST" "rm -rf $RD" </dev/null
else row x86_64 so inclient -; echo "NOTE  x86_64: no x86-64 host reachable, so the program was not run"; fi
row arm64-linux so inclient -
row android so inclient -
if command -v wine >/dev/null 2>&1; then row win64 dll inclient.exe run_wine
else row win64 dll inclient.exe -; echo "NOTE  win64: no wine, so the program was not run"; fi

[ $fail = 0 ] && echo "install-name: all passed" || echo "install-name: $fail failed"
[ $fail = 0 ]
