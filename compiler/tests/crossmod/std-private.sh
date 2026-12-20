#!/bin/bash
# std-private.sh — a library's standard-library classes stay out of its
# clients' scope unless its public API names them, or the client imports the
# file itself (#1674), on every target this host can run.
#
#   bash tests/crossmod/std-private.sh
#
# libStpLib (stplib.xc) uses Sha512 behind a function that returns a plain
# value; libStpPub (stppub.xc) returns a Sha512 from a method. Their clients:
#
#   stpown     has a class of its own named Sha512. The library's is not in
#              its scope, so this is not a redefinition: it builds, and each
#              side calls its own class (before, it was refused).
#   stpuse     imports Sha512.xc itself: it sees the library's class and
#              uses the library's copy (no Sha512 code of its own).
#   stpnoimp   names Sha512 without importing Sha512.xc: refused, and the
#              error says to import Sha512.xc, which libStpLib uses privately.
#   stppubown  a class of its own named Sha512 against libStpPub, whose API
#              names Sha512: still refused, naming the library.
#
# Each is a MATRIX (xcc and xcc-xc for each half): the libraries and the
# programs each pairing makes are compared byte for byte, and the programs run.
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

WANT_OWN='own 21, library 171'
WANT_USE='program 171, library 171'

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
# The program's own Sha512 methods, by symbol: Mach-O and ELF images (nm
# reads no symbols from the win64 and wasm32 ones, so it finds none there).
owncopy() {  # <file>
    nm "$1" 2>/dev/null | awk '$2 ~ /^[tT]$/ && $3 ~ /Sha512\$/' | head -3
}
matrix() {  # <target> <lib extension, with its dot, or nothing> <exe suffix> <runner>
    local arch=$1 lx=$2 ext=$3 run=$4 L A p got lib
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        for lib in StpLib:stplib StpPub:stppub; do
            ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "lib${lib%%:*}$lx" "$T/${lib#*:}.xc" ) 2>"$d.err" \
                || { bad "$arch: $L could not build lib${lib%%:*}"; sed 's/^/        /' "$d.err"; continue 2; }
        done
        strings "$d/libStpLib"* 2>/dev/null | grep -q '"stdDecls":{[^}]*"Sha512":"Sha512.xc"' \
            || bad "$arch: $L's libStpLib does not say Sha512 comes from Sha512.xc"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: xcc's and xcc-xc's libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            for p in stpown stpuse; do
                ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "$p$ext" "$T/$p.xc" ) 2>"$d/$p.err" \
                    || { bad "$arch lib=$L app=$A: $p did not build"; sed 's/^/        /' "$d/$p.err"; continue; }
                [ $p = stpuse ] && [ -n "$(owncopy "$d/$p$ext")" ] && bad "$arch lib=$L app=$A: stpuse has Sha512 code of its own"
                got=$($run "$d" "$p$ext" 2>&1)
                local want=$WANT_OWN; [ $p = stpuse ] && want=$WANT_USE
                [ "$got" = "$want" ] || { bad "$arch lib=$L app=$A, $p:"; echo "$got" | sed 's/^/        /'; }
            done
            if ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "stpnoimp$ext" "$T/stpnoimp.xc" ) >"$d/noimp.err" 2>&1; then
                bad "$arch lib=$L app=$A: stpnoimp built, but it names Sha512 without importing Sha512.xc"
            else
                sed 's/\x1b\[[0-9;]*m//g' "$d/noimp.err" | grep -qF "error: Undefined identifier 'Sha512': Sha512 is in Sha512.xc, which libStpLib uses privately; #import \"Sha512.xc\" to use it here" \
                    || { bad "$arch lib=$L app=$A: stpnoimp's refusal does not say to import Sha512.xc"; sed 's/^/        /' "$d/noimp.err"; }
            fi
            if ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "stppubown$ext" "$T/stppubown.xc" ) >"$d/pub.err" 2>&1; then
                bad "$arch lib=$L app=$A: stppubown built, but libStpPub's API names Sha512"
            else
                sed 's/\x1b\[[0-9;]*m//g' "$d/pub.err" | grep -qF "error: Redefinition of class 'Sha512' (declared by libStpPub" \
                    || { bad "$arch lib=$L app=$A: stppubown's refusal does not name libStpPub"; sed 's/^/        /' "$d/pub.err"; }
            fi
        done
        # (wasm32 writes <prog>.js, .wasm and .html, not <prog> itself.)
        samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" \
            $(cd "$TMP/$arch/$L-xcc" && ls stpown$ext stpown.* stpuse$ext stpuse.* 2>/dev/null | grep -v '\.err$') \
            || bad "$arch lib=$L: xcc's and xcc-xc's programs differ"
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
        [ $fail = $before ] && echo "PASS  arm64: a library's private standard-library classes stay its own" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-stdpriv-$$
    matrix x86_64 .so "" run_x86
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a library's private standard-library classes stay its own (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 .dll .exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a library's private standard-library classes stay its own (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 "" "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: a library's private standard-library classes stay its own"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "std-private: all passed" || echo "std-private: $fail failed"
[ $fail = 0 ]
