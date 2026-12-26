#!/bin/bash
# stdstate.sh — one standard-library singleton per process across a library
# boundary, and a library's #defines in its clients (2026-10-23), on every
# target this host can run.
#
#   bash tests/crossmod/stdstate.sh
#
# A library exports the state of the standard-library files it was built with
# (globals, class static data); a program importing it, built from the same
# sources, binds to that copy instead of keeping its own. Before, each image
# had its own RunLoop.main(): a program's posts never reached the library's
# loop, and OperationQueue.main(), NotificationCenter.shared() and Null.null()
# were two objects each. And a library's own #defines are in its interface,
# so a client has them (in #if too) as an #import of the source would give.
#
#   library  libSsLib (sslib.xc, --emit-lib) and its client ssclient.xc, a
#            compiler MATRIX (xcc, xcc-xc for each half); the two compilers'
#            libraries and the programs are compared byte for byte, and the
#            programs run.
#   mismatch a library built from a standard library that differs in a file
#            both sides compile (the prelude's Map.xc): by a comment or a
#            method body, the client binds the library's copy of the file and
#            runs; by a method's signature, the client takes the file from the
#            library, as a provided file, and runs on the library's Map
#            (#1762). A file a program compiles from source (Url.xc) whose
#            declarations differ is refused, naming the difference (arm64). In a
#            file the library provides (Null.xc) the
#            program uses the library's (#1695).
#   par      the library built with Par.xc, so its state is bound to
#            libRuntime's, and it provides the rest (arm64, #1649, #1695); and
#            built from a RunLoop.xc that differs, which is the library's own.
#
#   arm64   built and run here (macOS arm64 host)
#   x86_64  run on $XTC_X86_HOST / $XTC_LINUX_HOST
#   win64   run under wine
#   wasm32  run under node (no RunLoop: it needs threads)
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
export WINEDLLOVERRIDES="winedbg.exe=d;${WINEDLLOVERRIDES:-}"
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# The x86-64 Linux libRuntime a program built here takes when this tree has
# it (as a release does): copied beside the program on the Linux host, where
# its RUNPATH's $ORIGIN finds it. Empty in a tree without it (the gate's).
RTX=$(ls "$ROOT/support/runtime-lib/x86_64-linux/libRuntime.so" 2>/dev/null)
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"

ONE=$'one OperationQueue.main(): 1\none NotificationCenter.shared(): 1\none Null.null(): 1\nthe library\'s defines: 42 14'
WANT=$'library ran 1 of the program\'s posts, hits 1\none RunLoop.main(): 1\n'"$ONE"
WANT_WASM="$ONE"

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
buildlib() {  # <target> <compiler> <dir> <libfile> [root]
    local a=$1 c=$2 d=$3 lib=$4 r=${5:-$(homefor "$1")}
    mkdir -p "$d"
    ( cd "$d" && "$BIN/$c" --emit-lib -A "$a" -H "$r" -q -o "$lib" "$T/sslib.xc" )
}
buildapp() {  # <target> <compiler> <dir> <output>
    local a=$1 c=$2 d=$3 out=$4
    ( cd "$d" && "$BIN/$c" -A "$a" -H "$(homefor "$a")" -q -L . -o "$out" "$T/ssclient.xc" )
}
libmatrix() {  # <target> <libfile> <program> <runner> <want>
    local arch=$1 lib=$2 prog=$3 run=$4 want=$5 L A got
    for L in xcc xcc-xc; do
        buildlib "$arch" "$L" "$TMP/$arch/lib-$L" "$lib" || bad "$arch: $L could not build the library"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: the two compilers' libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            buildapp "$arch" "$A" "$d" "$prog" 2>"$d/err" || { bad "$arch lib=$L app=$A: ssclient did not build"; sed 's/^/        /' "$d/err"; continue; }
            got=$($run "$d" "$prog" 2>&1)
            [ "$got" = "$want" ] || { bad "$arch lib=$L app=$A:"; echo "$got" | sed 's/^/        /'; }
        done
        # …and against one library, the two compilers' programs are the same
        # bytes (they differed by the order of the library's stdImports, and
        # so of a trampoline, until 2026-10-24).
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
    scp -q "$1/$2" $(ls "$1"/*.so 2>/dev/null) "$(rowlib x86_64)" "$HOST:$RD/"
    ssh "$HOST" "cd $RD && LD_LIBRARY_PATH=. ./$2" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        libmatrix arm64 libSsLib.dylib ssclient run_native "$WANT"
        # A library from other standard-library sources, in a file both sides
        # compile: the program binds the library's copy of that file where
        # their declarations agree, and takes the file from the library where
        # they do not (#1762), so there is one copy and one singleton. A
        # comment, a body and a signature edit link, run, and leave the
        # program no Map body of its own. A method added to Url.xc, which a
        # program compiles from source, is refused, saying where, and nothing
        # is written.
        for kind in comment body signature kept; do
            mkdir -p "$TMP/other-$kind"
            cp -R "$ROOT/support" "$TMP/other-$kind/support"
            mkdir -p "$TMP/other-$kind/support/crypto" && cp -R "$ROOT/../frameworks/crypto/lib" "$TMP/other-$kind/support/crypto/lib"
            f=Map.xc; [ $kind = kept ] && f=Url.xc
            m="$TMP/other-$kind/support/generic/lib/$f"
            case $kind in
                comment)   printf '\n// a different standard library\n' >> "$m" ;;
                body)      perl -0pi -e 's/return _count == \(u32\)0;/u32 n = _count;\n        return n == (u32)0;/' "$m" ;;
                signature) perl -0pi -e 's/bool isEmpty\(void\)\n        \{\n        return _count == \(u32\)0;/u8 isEmpty(void)\n        {\n        return _count == (u32)0 ? (u8)1 : (u8)0;/' "$m" ;;
                kept)      perl -0pi -e 's/    String\* query\(void\)\n/    u32 extra(void)\n        {\n        return (u32)1;\n        }\n    String* query(void)\n/' "$m" ;;
            esac
            cmp -s "$m" "$ROOT/support/generic/lib/$f" && { bad "arm64 $kind: the edit did not apply"; continue; }
            d="$TMP/arm64/mismatch-$kind"
            first=
            for L in xcc xcc-xc; do
                buildlib arm64 "$L" "$d-$L" libSsLib.dylib "$TMP/other-$kind" || { bad "arm64 $kind: $L could not build the library"; continue; }
                if [ $kind = kept ]; then
                    buildapp arm64 "$L" "$d-$L" ssclient 2>"$d-$L/err" && bad "arm64 kept: $L linked a library whose Url.xc differs"
                    grep -qx "xcc: error: libSsLib.dylib was built from a different Url.xc than this xcc's, and Url's methods differ from libSsLib.dylib's at Url.query, so a program cannot use it: rebuild it with this xcc" "$d-$L/err" \
                        || { bad "arm64 kept: $L did not say why it refused:"; sed 's/^/        /' "$d-$L/err"; }
                    [ -e "$d-$L/ssclient" ] && bad "arm64 kept: $L wrote a program it refused"
                    [ -z "$first" ] && first=$(cat "$d-$L/err") || [ "$(cat "$d-$L/err")" = "$first" ] \
                        || bad "arm64 kept: the refusals differ between the compilers"
                    continue
                fi
                buildapp arm64 "$L" "$d-$L" ssclient 2>"$d-$L/err" \
                    || { bad "arm64 $kind: $L refused a library whose Map differs"; sed 's/^/        /' "$d-$L/err"; continue; }
                got=$(run_native "$d-$L" ssclient)
                [ "$got" = "$WANT" ] || { bad "arm64 $kind, $L:"; echo "$got" | sed 's/^/        /'; }
                nm "$d-$L/ssclient" | grep -q ' [Tt] _Map\$' && bad "arm64 $kind: $L's program has Map bodies of its own"
                [ -z "$first" ] && first=$(cd "$d-$L" && shasum ssclient | cut -d' ' -f1) \
                    || [ "$(cd "$d-$L" && shasum ssclient | cut -d' ' -f1)" = "$first" ] \
                    || bad "arm64 $kind: the programs differ between the compilers"
            done
        done
        # …but in a file the library provides (Null.xc), the program compiles
        # none of it and uses the library's: linked, one singleton (#1695).
        mkdir -p "$TMP/other-null"
        cp -R "$ROOT/support" "$TMP/other-null/support"
        mkdir -p "$TMP/other-null/support/crypto" && cp -R "$ROOT/../frameworks/crypto/lib" "$TMP/other-null/support/crypto/lib"
        printf '\n// a different standard library\n' >> "$TMP/other-null/support/generic/lib/Null.xc"
        for L in xcc xcc-xc; do
            d="$TMP/arm64/provided-$L"
            buildlib arm64 "$L" "$d" libSsLib.dylib "$TMP/other-null" || { bad "arm64 provided: $L could not build the library"; continue; }
            buildapp arm64 "$L" "$d" ssclient 2>"$d/err" \
                || { bad "arm64 provided: $L refused a library whose differing file it provides"; sed 's/^/        /' "$d/err"; continue; }
            got=$(run_native "$d" ssclient 2>&1)
            [ "$got" = "$WANT" ] || { bad "arm64 provided, $L:"; echo "$got" | sed 's/^/        /'; }
        done
        # A chain: libSsChain imports libSsLib, and a program imports only
        # libSsChain. Its singletons must be libSsLib's (the second library
        # names the first as the owner of its state, and the program imports
        # that library too); it kept its own copy before (2026-10-24).
        WANT_CHAIN=$'one OperationQueue.main(): 1\none NotificationCenter.shared(): 1\none Null.null(): 1'
        for L in xcc xcc-xc; do
            d="$TMP/arm64/chain-$L"
            buildlib arm64 "$L" "$d" libSsLib.dylib || { bad "arm64 chain: $L could not build libSsLib"; continue; }
            ( cd "$d" && "$BIN/$L" --emit-lib -A arm64 -H "$ROOT" -q -L . -o libSsChain.dylib "$T/sschain.xc" ) 2>"$d/err1" \
                || { bad "arm64 chain: $L could not build libSsChain"; sed 's/^/        /' "$d/err1"; continue; }
            ( cd "$d" && "$BIN/$L" -A arm64 -H "$ROOT" -q -L . -o sschainclient "$T/sschainclient.xc" ) 2>"$d/err2" \
                || { bad "arm64 chain: $L: sschainclient did not build"; sed 's/^/        /' "$d/err2"; continue; }
            got=$(run_native "$d" sschainclient 2>&1)
            [ "$got" = "$WANT_CHAIN" ] || { bad "arm64 chain, $L:"; echo "$got" | sed 's/^/        /'; }
        done
        # A library whose standard-library state is bound to libRuntime's
        # (it imports Par.xc, which libRuntime provides) has classes of its own
        # besides, which it provides: its clients compiled them again, with a
        # NotificationCenter.shared() of their own, before (#1649, #1695).
        if [ -f "$ROOT/support/runtime-lib/arm64-macos/libRuntime.dylib" ]; then
            for L in xcc xcc-xc; do
                d="$TMP/arm64/par-$L"; mkdir -p "$d"
                ( cd "$d" && "$BIN/$L" --emit-lib -A arm64 -H "$ROOT" -q -o libSsLib.dylib "$T/sspar.xc" ) 2>"$d/err1" \
                    || { bad "arm64 par: $L could not build the library"; sed 's/^/        /' "$d/err1"; continue; }
                strings "$d/libSsLib.dylib" | grep -q '"stdState":"@libRuntime.dylib"' \
                    || bad "arm64 par: $L's library does not name libRuntime as its state's owner"
                strings "$d/libSsLib.dylib" | grep -q '"provides":\[[^]]*"RunLoop.xc"' \
                    || bad "arm64 par: $L's library does not provide RunLoop.xc"
                buildapp arm64 "$L" "$d" ssclient 2>"$d/err2" \
                    || { bad "arm64 par: $L: ssclient did not build"; sed 's/^/        /' "$d/err2"; continue; }
                got=$(run_native "$d" ssclient 2>&1)
                [ "$got" = "$WANT" ] || { bad "arm64 par, $L:"; echo "$got" | sed 's/^/        /'; }
            done
            samefiles "$TMP/arm64/par-xcc" "$TMP/arm64/par-xcc-xc" libSsLib.dylib ssclient \
                || bad "arm64 par: the two compilers' library or program differ"
            # …built from a RunLoop.xc that differs (one of its own files, not
            # libRuntime's): the library provides it, so the program compiles
            # none of it and uses the library's (#1695). It was refused before,
            # when the program kept a copy.
            mkdir -p "$TMP/other-rl"
            cp -R "$ROOT/support" "$TMP/other-rl/support"
            mkdir -p "$TMP/other-rl/support/crypto" && cp -R "$ROOT/../frameworks/crypto/lib" "$TMP/other-rl/support/crypto/lib"
            printf '\n// a different standard library\n' >> "$TMP/other-rl/support/generic/lib/RunLoop.xc"
            for L in xcc xcc-xc; do
                d="$TMP/arm64/par-other-$L"; mkdir -p "$d"
                ( cd "$d" && "$BIN/$L" --emit-lib -A arm64 -H "$TMP/other-rl" -q -o libSsLib.dylib "$T/sspar.xc" ) 2>"$d/err1" \
                    || { bad "arm64 par other: $L could not build the library"; sed 's/^/        /' "$d/err1"; continue; }
                buildapp arm64 "$L" "$d" ssclient 2>"$d/err2" \
                    || { bad "arm64 par other: $L refused a library whose differing file it provides"; sed 's/^/        /' "$d/err2"; continue; }
                got=$(run_native "$d" ssclient 2>&1)
                [ "$got" = "$WANT" ] || { bad "arm64 par other, $L:"; echo "$got" | sed 's/^/        /'; }
            done
        fi
        [ $fail = $before ] && echo "PASS  arm64: one stdlib singleton per process across a library" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-stdstate-$$
    libmatrix x86_64 libSsLib.so ssclient run_x86 "$WANT"
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: one stdlib singleton per process across a library (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    libmatrix win64 libSsLib.dll ssclient.exe run_wine "$WANT"
    [ $fail = $before ] && echo "PASS  win64: one stdlib singleton per process across a library (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    libmatrix wasm32 libSsLib ssclient run_node "$WANT_WASM"
    [ $fail = $before ] && echo "PASS  wasm32: one stdlib singleton per process across a library"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "stdstate: all passed" || echo "stdstate: $fail failed"
[ $fail = 0 ]
