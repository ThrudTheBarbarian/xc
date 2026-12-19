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
#   win64   built here, run under wine when it is installed (the DLL, and a
#           program that links it, import libRuntime.dll, which the link
#           copies beside each; a program that links no xc library stays a
#           standalone .exe, and an object link of objects that import one
#           is refused, -flto too)
#   x86_64  built here (with the row's libRuntime, built for the test when
#           this tree has none), run here on an x86-64 Linux host, else on
#           $XTC_X86_HOST / $XTC_LINUX_HOST when reachable
#
# A program that can load xc code at run time shares the runtime too: one that
# imports Plugin (tests/bundle/plughost.xc) links libRuntime on every target,
# win64's included, though it links no xc library. On win64 under wine, a
# signed bundle is then loaded into it and called.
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

# matrix <target> <libfile> <runner> [program]: each compiler's library, each
# compiler's program against it, run; the compilers' files compared.
matrix() {
    local arch=$1 lib=$2 run=$3 prog=${4:-orclient} L A got
    for L in xcc xcc-xc; do
        buildlib "$arch" "$L" "$TMP/$arch/lib-$L" "$lib" || bad "$arch: $L could not build the library"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: the two compilers' libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            buildapp "$arch" "$A" "$d" "$prog" 2>"$d/err" \
                || { bad "$arch lib=$L app=$A: $prog did not build"; sed 's/^/        /' "$d/err"; continue; }
            [ -n "$run" ] || continue
            got=$($run "$d" "$prog" 2>&1)
            [ "$got" = "$WANT" ] || { bad "$arch lib=$L app=$A:"; echo "$got" | sed 's/^/        /'; }
        done
        # The programs are compared on a macOS host. On a Linux host the two
        # compilers' RUNPATH differ for `-L .` (one keeps the relative
        # directory), a difference of their own, not this test's.
        if [ "$(uname -s)" = Darwin ]; then
            samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" "$prog" \
                || bad "$arch lib=$L: the two compilers' $prog differs"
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

# win64: the DLL, and a program because it links it, import libRuntime.dll
# (the row's, built for the test when this tree has none), and each link
# copies it beside its image, where Windows looks first.
before=$fail
run_wine() { ( cd "$1" && WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all wine "./$2" 2>/dev/null | tr -d '\r' ); }
if command -v wine >/dev/null 2>&1; then
    matrix win64 libOrLib.dll run_wine orclient.exe
    WHERE="run under wine"
else
    matrix win64 libOrLib.dll "" orclient.exe
    WHERE="built, not run: no wine"
fi
for L in xcc xcc-xc; do
    for f in lib-$L/libRuntime.dll $L-xcc/libRuntime.dll; do
        cmp -s "$TMP/win64/$f" "$(rowlib win64)" || bad "win64: $f is not the row's libRuntime.dll beside its image"
    done
    grep -q 'libRuntime\.dll' "$TMP/win64/$L-xcc/orclient.exe" || bad "win64 lib=$L: the program does not import libRuntime.dll"
done
refusals win64 libOrLib.dll
# A program that links no xc library keeps its runtime: a standalone .exe,
# with no libRuntime.dll to import or copy.
d="$TMP/win64/alone"; mkdir -p "$d"
cat > "$d/alone.xc" <<'XC'
class Box { i64 v; }
class Keep { weak : Box* b; }
void make(Keep* k) { Box* b = new Box(); b.v = 6; k.b = b; }
i32 main(void)
    {
    Keep* k = new Keep();
    make(k);
    Stdio.printf("alone: box %s\n", k.b == (Box*)0 ? "gone" : "still set");
    return 0;
    }
XC
for A in xcc xcc-xc; do
    mkdir -p "$d/$A"
    ( cd "$d/$A" && "$BIN/$A" -A win64 -H "$(homefor win64)" -q -o alone.exe ../alone.xc ) \
        || { bad "win64: $A could not build a program that links no library"; continue; }
    grep -q 'libRuntime\.dll' "$d/$A/alone.exe" && bad "win64: $A's program that links no library imports libRuntime.dll"
    [ -e "$d/$A/libRuntime.dll" ] && bad "win64: $A copied libRuntime.dll beside a program that links no library"
    if command -v wine >/dev/null 2>&1; then
        got=$(run_wine "$d/$A" alone.exe)
        [ "$got" = "alone: box gone" ] || bad "win64: $A's standalone program said: $got"
    fi
done
cmp -s "$d/xcc/alone.exe" "$d/xcc-xc/alone.exe" || bad "win64: the two compilers' standalone programs differ"
# An object link keeps the runtime its objects carry, so objects that import
# an xc library are refused, -flto too, in the same words, and nothing written.
d="$TMP/win64/objs"; mkdir -p "$d"; cp "$TMP/win64/lib-xcc"/* "$d/"
for A in xcc xcc-xc; do
    ( cd "$d" && "$BIN/$A" -c -A win64 -H "$(homefor win64)" -q -L . -o orclient-$A.o "$T/orclient.xc" ) \
        || { bad "win64: $A could not compile the client with -c"; continue; }
done
for lto in "" -flto; do
    first=
    for A in xcc xcc-xc; do
        out=$(cd "$d" && "$BIN/$A" $lto -A win64 -H "$(homefor win64)" -q -L . -o objprog-$A.exe orclient-$A.o 2>&1) \
            && bad "win64: $A ${lto:-object} link of objects that import an xc library was not refused"
        case "$out" in
            *"but a win64 object link cannot record a DLL dependency for them yet"*) ;;
            *) bad "win64: $A did not say why it refused a ${lto:-plain} object link: $out" ;;
        esac
        [ -e "$d/objprog-$A.exe" ] && bad "win64: $A wrote a program it refused"
        # The library as each compiler recorded it for -L . (one keeps "./").
        out=${out//.\/libOrLib/libOrLib}
        [ -z "$first" ] && first=$out || [ "$out" = "$first" ] || bad "win64: the two compilers refuse a ${lto:-plain} object link in different words"
    done
done
[ $fail = $before ] && echo "PASS  win64: one runtime with a library ($WHERE)"

# plughost <target> <runtime file name> <output>: a program that imports
# Plugin, from both compilers, links libRuntime (and on win64 has the copy
# beside it); the two compilers' programs are the same.
plughost() {
    local arch=$1 rt=$2 out=$3 A d
    for A in xcc xcc-xc; do
        d="$TMP/$arch/plug-$A"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -o "$out" "$ROOT/tests/bundle/plughost.xc" ) \
            || { bad "$arch: $A could not build a program that imports Plugin"; continue; }
        grep -q "${rt//./\\.}" "$d/$out" || bad "$arch: $A's program that imports Plugin does not link $rt"
    done
    [ "$arch" = win64 ] && for A in xcc xcc-xc; do
        cmp -s "$TMP/win64/plug-$A/libRuntime.dll" "$(rowlib win64)" \
            || bad "win64: $A did not copy libRuntime.dll beside a program that imports Plugin"
    done
    samefiles "$TMP/$arch/plug-xcc" "$TMP/$arch/plug-xcc-xc" "$out" \
        || bad "$arch: the two compilers' programs that import Plugin differ"
}
before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) plughost arm64 libRuntime.dylib plughost ;;
esac
plughost x86_64 libRuntime.so plughost
plughost android libRuntime.so plughost
plughost win64 libRuntime.dll plughost.exe
# …and under wine, a signed bundle loaded into it shares that runtime: the
# plugin imports libRuntime.dll, which the process has already.
if command -v wine >/dev/null 2>&1 && [ -e "$TMP/win64/plug-xcc/plughost.exe" ]; then
    d="$TMP/win64/plug-xcc"
    ( cd "$d" && "$BIN/xcc-xc" --bundle spice --bundle-key "$TMP/win64/key" --bundle-name spice -A win64 \
          -H "$(homefor win64)" -q -o "$TMP/win64/spice.dll" "$ROOT/tests/bundle/spice.xc" >/dev/null ) \
        || bad "win64: could not build the spice bundle"
    got=$(cd "$d" && XCC_PLUGIN_STORE="$d/store" WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all \
          wine ./plughost.exe spice yes 2>/dev/null | tr -d '\r')
    case "$got" in
        *"run -> 17"*) ;;
        *) bad "win64: a plugin loaded into a program that imports Plugin did not run:"; echo "$got" | sed 's/^/        /' ;;
    esac
fi
[ $fail = $before ] && echo "PASS  a program that imports Plugin shares libRuntime"

[ $fail = 0 ] && echo "one-runtime: PASS" || echo "one-runtime: $fail failure(s)"
exit $((fail > 0))
