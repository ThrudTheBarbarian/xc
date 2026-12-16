#!/bin/bash
# one-runtime.sh — a program and the xc library it links share one runtime
# (#1642), on every target this host can build and run.
#
#   bash tests/crossmod/one-runtime.sh
#
# A class instance's weak references are listed in a table of the runtime that
# registered them. A program that carried a runtime of its own beside its
# library's left weak references set after their object died. orlib.xc
# (--emit-lib) and its client orclient.xc check, across the boundary:
#   - a weak reference the library holds to a program object that dies;
#   - a weak reference the program holds to a library object the library frees;
#   - a NotificationCenter observer of the program's that dies;
#   - a singleton both sides reach.
# Each is a compiler MATRIX (xcc, xcc-xc for each half), the two compilers'
# libraries and programs compared byte for byte. Then the refusals, from both
# compilers with the same words: a program that links an xc library while it
# has a runtime of its own (XCC_NO_RUNTIME_LIB=1), and a program that links a
# library built with a runtime of its own.
#
#   arm64   built and run here (macOS arm64 host)
#   android built here, run over adb when a device or emulator is up (an
#           android program always shares libRuntime.so, pushed beside it)
#   win64   refused: a program or DLL that links an xc library (no shared
#           runtime there yet)
#   x86_64  built here (with the row's libRuntime, built for the test when
#           this tree has none), run here on an x86-64 Linux host, else on
#           $XTC_X86_HOST / $XTC_LINUX_HOST when reachable
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"

WANT=$'view 7 got 1\nlib: target gone\nclient: thing 5\nclient: thing gone\nview 9 pinged\nobservers 0\ncounter 41'

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}

buildlib() {  # <target> <compiler> <dir> <libfile>
    local a=$1 c=$2 d=$3 lib=$4
    mkdir -p "$d"
    ( cd "$d" && "$BIN/$c" --emit-lib -A "$a" -H "$(homefor "$a")" -q -o "$lib" "$T/orlib.xc" )
}
buildapp() {  # <target> <compiler> <dir> <output>
    local a=$1 c=$2 d=$3 out=$4
    ( cd "$d" && "$BIN/$c" -A "$a" -H "$(homefor "$a")" -q -L . -o "$out" "$T/orclient.xc" )
}

# matrix <target> <libfile> <runner>: each compiler's library, each
# compiler's program against it, run; the compilers' files compared.
matrix() {
    local arch=$1 lib=$2 run=$3 L A got
    for L in xcc xcc-xc; do
        buildlib "$arch" "$L" "$TMP/$arch/lib-$L" "$lib" || bad "$arch: $L could not build the library"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: the two compilers' libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            buildapp "$arch" "$A" "$d" orclient 2>"$d/err" \
                || { bad "$arch lib=$L app=$A: orclient did not build"; sed 's/^/        /' "$d/err"; continue; }
            [ -n "$run" ] || continue
            got=$($run "$d" orclient 2>&1)
            [ "$got" = "$WANT" ] || { bad "$arch lib=$L app=$A:"; echo "$got" | sed 's/^/        /'; }
        done
        # The programs are compared on a macOS host. On a Linux host the two
        # compilers' RUNPATH differ for `-L .` (one keeps the relative
        # directory), a difference of their own, not this test's.
        if [ "$(uname -s)" = Darwin ]; then
            samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" orclient \
                || bad "$arch lib=$L: the two compilers' orclient differs"
        fi
    done
}

# refusals <target> <libfile>: both refusals, from both compilers, in the same
# words, and no program written.
refusals() {
    local arch=$1 lib=$2 A out first
    local d="$TMP/$arch/refuse-own"
    mkdir -p "$d"; cp "$TMP/$arch/lib-xcc"/* "$d/"
    first=
    for A in xcc xcc-xc; do
        out=$(cd "$d" && XCC_NO_RUNTIME_LIB=1 "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o orclient-$A "$T/orclient.xc" 2>&1) \
            && bad "$arch: $A linked an xc library into a program with a runtime of its own"
        case "$out" in
            *"is an xc library, and a program that links one must share its runtime (libRuntime), but this build has a runtime of its own (XCC_NO_RUNTIME_LIB=1)"*) ;;
            *) bad "$arch: $A did not say why it refused a program with a runtime of its own: $out" ;;
        esac
        [ -e "$d/orclient-$A" ] && bad "$arch: $A wrote a program it refused"
        out=${out//$d\//}
        [ -z "$first" ] && first=$out || [ "$out" = "$first" ] || bad "$arch: the two compilers refuse in different words"
    done
    d="$TMP/$arch/refuse-lib"
    mkdir -p "$d"
    ( cd "$d" && XCC_NO_RUNTIME_LIB=1 "$BIN/xcc-xc" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "$lib" "$T/orlib.xc" ) \
        || { bad "$arch: no library with a runtime of its own to refuse"; return; }
    first=
    for A in xcc xcc-xc; do
        out=$(cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o orclient-$A "$T/orclient.xc" 2>&1) \
            && bad "$arch: $A linked an xc library built with a runtime of its own"
        case "$out" in
            *"is an xc library built with a runtime of its own, which a program cannot share: rebuild it with this xcc"*) ;;
            *) bad "$arch: $A did not say why it refused a library with a runtime of its own: $out" ;;
        esac
        out=${out//$d\//}
        [ -z "$first" ] && first=$out || [ "$out" = "$first" ] || bad "$arch: the two compilers refuse in different words"
    done
}

run_native() { ( cd "$1" && "./$2" ); }
# run_here <dir> <prog> — on this x86-64 Linux host, with the row's libRuntime.
run_here() { ( cd "$1" && cp "$(rowlib x86_64)" . && LD_LIBRARY_PATH=. "./$2" ); }
# run_remote <dir> <prog> — the program, its library and libRuntime, run on $HOST.
run_remote() {
    ssh "$HOST" "rm -rf $RD && mkdir -p $RD" </dev/null
    scp -q "$1/$2" "$1"/*.so "$(rowlib x86_64)" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. ./$2" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        matrix arm64 libOrLib.dylib run_native
        refusals arm64 libOrLib.dylib
        [ $fail = $before ] && echo "PASS  arm64: one runtime with a library" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then
    matrix x86_64 libOrLib.so run_here
    WHERE="run here"
elif [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-one-runtime-$$
    matrix x86_64 libOrLib.so run_remote
    ssh "$HOST" "rm -rf $RD" </dev/null
    WHERE="run on $HOST"
else
    matrix x86_64 libOrLib.so ""
    WHERE="built, not run: no x86-64 host reachable"
fi
refusals x86_64 libOrLib.so
[ $fail = $before ] && echo "PASS  x86_64: one runtime with a library ($WHERE)"

before=$fail
: "${ANDROID_HOME:=$HOME/Library/Android/sdk}"
ADB="$ANDROID_HOME/platform-tools/adb"
# run_adb <dir> <prog> — the program, its library and libRuntime.so, run in a
# private directory on the device.
run_adb() {
    local rd=/data/local/tmp/xc-one-runtime-$$
    "$ADB" shell "rm -rf $rd && mkdir -p $rd" </dev/null >/dev/null
    "$ADB" push "$1"/*.so "$(rowlib android)" "$1/$2" "$rd/" >/dev/null 2>&1
    "$ADB" shell "cd $rd && LD_LIBRARY_PATH=. ./$2; s=\$?; cd / && rm -rf $rd; exit \$s" </dev/null 2>&1 | tr -d '\r'
}
if [ -x "$ADB" ] && [ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
    matrix android libOrLib.so run_adb
    WHERE="run over adb"
else
    matrix android libOrLib.so ""
    WHERE="built, not run: no device or emulator visible to adb"
fi
refusals android libOrLib.so
[ $fail = $before ] && echo "PASS  android: one runtime with a library ($WHERE)"

# win64 has no shared runtime yet: a program, and a DLL, that links an xc
# library is refused, from both compilers in the same words, and nothing is
# written.
before=$fail
d="$TMP/win64"; mkdir -p "$d"
( cd "$d" && "$BIN/xcc-xc" --emit-lib -A win64 -H "$ROOT" -q -o libOrLib.dll "$T/orlib.xc" ) \
    || bad "win64: no library to refuse"
for kind in program dll; do
    first=
    for A in xcc xcc-xc; do
        if [ $kind = program ]; then o=orclient-$A.exe; f=; else o=liborclient-$A.dll; f=--emit-lib; fi
        out=$(cd "$d" && env -u XCC_INTERNAL_TEST_WIN64_TWO_RUNTIMES "$BIN/$A" -A win64 $f -H "$ROOT" -q -L . -o "$o" "$T/orclient.xc" 2>&1) \
            && bad "win64: $A linked an xc library into a $kind"
        case "$out" in
            *"error: libOrLib.dll is an xc library, and on win64 a program cannot share its runtime with one yet, so each would carry its own: build the library's sources into the program instead"*) ;;
            *) bad "win64: $A did not say why it refused a $kind: $out" ;;
        esac
        [ -e "$d/$o" ] && bad "win64: $A wrote a $kind it refused"
        [ -z "$first" ] && first=$out || [ "$out" = "$first" ] || bad "win64: the two compilers refuse a $kind in different words"
    done
done
[ $fail = $before ] && echo "PASS  win64: a program or DLL that links an xc library is refused (no shared runtime yet)"

[ $fail = 0 ] && echo "one-runtime: PASS" || echo "one-runtime: $fail failure(s)"
exit $((fail > 0))
