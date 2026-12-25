#!/bin/bash
# lib-globals.sh — a library's public globals reach its clients through its
# interface (#1635), on every target this host can run.
#
#   bash tests/crossmod/lib-globals.sh
#
# libLgLib (lglib.xc) has a zero-initialised u32, an initialised u32, an i64
# and a class pointer, all public, and a `static` u32. Its interface records
# the four public ones (name, type, how each starts) and the library exports
# each, the zero-initialised ones too. Its clients:
#
#   lguse    reads and writes each by name with no declaration of its own;
#            the library's accessors see the writes.
#   lgsame   declares gCount itself with the library's type: the same variable.
#   lgwrong  declares gCount as a u16: refused, naming the library's type.
#   lgdef    defines gSeed again: refused.
#   lghid    names the static gHidden: an undefined identifier.
#
# Then the load-time check: the library is rebuilt with gSeed a u16. lguse,
# which names gSeed, is refused when it loads; lgsame, which names only
# gCount, still runs. On arm64 the library is also built as an object (-c)
# and linked into lguse.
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

WANT_USE='count 2/2 seed 14/14 big -4/-4 box 42 hidden 5'
WANT_SAME='same 5'

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
# refused <dir> <compiler> <arch> <ext> <prog> <message>: the build fails and says so.
refused() {
    local d=$1 c=$2 a=$3 ext=$4 p=$5 msg=$6
    if ( cd "$d" && "$BIN/$c" -A "$a" -H "$(homefor "$a")" -q -L . -o "$p$ext" "$T/$p.xc" ) >"$d/$p.err" 2>&1; then
        bad "$a $d: $p built, but it should be refused ($msg)"
    else
        sed 's/\x1b\[[0-9;]*m//g' "$d/$p.err" | grep -qF "$msg" \
            || { bad "$a $d: $p is refused without \"$msg\""; sed 's/^/        /' "$d/$p.err" | head -3; }
    fi
}
matrix() {  # <target> <lib extension, with its dot, or nothing> <exe suffix> <runner>
    local arch=$1 lx=$2 ext=$3 run=$4 L A p got want
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "libLgLib$lx" "$T/lglib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build libLgLib"; sed 's/^/        /' "$d.err"; return; }
        # Every `globals` list: the interface's own, and those of the standard-
        # library files it records (`bindableDecls`, #1762), which sort ahead
        # of it; only the library's own names these globals.
        local iface; iface=$(strings "$d/libLgLib"* 2>/dev/null | grep -o '"globals":\[[^]]*\]')
        for g in '"name":"gCount","type":"u32"' '"name":"gSeed","type":"u32"' '"name":"gBig","type":"i64"' '"name":"gBox","type":"Box\*"'; do
            echo "$iface" | grep -q "$g" || bad "$arch: $L's libLgLib does not record $g"
        done
        echo "$iface" | grep -q gHidden && bad "$arch: $L's libLgLib records the static gHidden"
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: xcc's and xcc-xc's libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            for p in lguse lgsame; do
                ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "$p$ext" "$T/$p.xc" ) 2>"$d/$p.err" \
                    || { bad "$arch lib=$L app=$A: $p did not build"; sed 's/^/        /' "$d/$p.err" | head -4; continue; }
                got=$($run "$d" "$p$ext" 2>&1)
                want=$WANT_USE; [ $p = lgsame ] && want=$WANT_SAME
                [ "$got" = "$want" ] || { bad "$arch lib=$L app=$A, $p:"; echo "$got" | sed 's/^/        /' | head -4; }
            done
            refused "$d" "$A" "$arch" "$ext" lgwrong "'gCount' is a u32 in libLgLib"
            refused "$d" "$A" "$arch" "$ext" lgdef "'gSeed' is a global of libLgLib"
            refused "$d" "$A" "$arch" "$ext" lghid "Undefined identifier 'gHidden'"
        done
        samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" \
            $(cd "$TMP/$arch/$L-xcc" && ls lguse$ext lguse.* lgsame$ext lgsame.* 2>/dev/null | grep -v '\.err$') \
            || bad "$arch lib=$L: xcc's and xcc-xc's programs differ"
    done
    # The load-time check: gSeed becomes a u16 in a rebuilt library.
    local d="$TMP/$arch/xcc-xc-xcc-xc" old
    old=$(strings "$d"/libLgLib* 2>/dev/null | grep -o '__xcc_global_abi_gSeed_[0-9a-f]*' | head -1)
    sed 's/^u32 gSeed = 7;/u16 gSeed = (u16)7;/' "$T/lglib.xc" > "$TMP/lglib2.xc"
    ( cd "$d" && "$BIN/xcc-xc" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "libLgLib$lx" "$TMP/lglib2.xc" ) 2>"$d/lib2.err" \
        || { bad "$arch: the changed library does not build"; return; }
    # Wine starts a program whose import it cannot resolve (it stubs the
    # import), so win64 shows the check by the names: the old client imports
    # the old check, which the changed library no longer exports. Windows
    # refuses that pair at load (STATUS_ENTRYPOINT_NOT_FOUND, checked on
    # Windows 10).
    if [ "$arch" = win64 ]; then
        strings "$d/lguse$ext" | grep -q "$old" || bad "win64: lguse does not import gSeed's check ($old)"
        strings "$d"/libLgLib* | grep -q "$old" && bad "win64: the changed library still exports gSeed's old check"
    else
        got=$($run "$d" "lguse$ext" 2>&1)
        [ "$got" = "$WANT_USE" ] && bad "$arch: lguse ran against a library whose gSeed changed type"
    fi
    got=$($run "$d" "lgsame$ext" 2>&1)
    [ "$got" = "$WANT_SAME" ] || { bad "$arch: lgsame, which names only gCount, no longer runs against the changed library"; echo "$got" | sed 's/^/        /' | head -3; }
}

# The same library as an object (-c), linked into its client: the client
# imports the object's interface and the object defines each global's check.
objects() {
    local c d got
    for c in xcc xcc-xc; do
        d="$TMP/obj-$c"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$c" -q -A arm64 -H "$ROOT" -c -o LgLib.o "$T/lglib.xc" \
            && "$BIN/$c" -q -A arm64 -H "$ROOT" -L . -o lguse "$T/lguse.xc" -Wl,LgLib.o ) > "$d/err" 2>&1 \
            || { bad "arm64 objects ($c): lguse does not build against LgLib.o"; sed 's/^/        /' "$d/err" | head -4; continue; }
        got=$(cd "$d" && ./lguse 2>&1)
        [ "$got" = "$WANT_USE" ] || { bad "arm64 objects ($c): lguse"; echo "$got" | sed 's/^/        /' | head -3; }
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
        objects
        [ $fail = $before ] && echo "PASS  arm64: a library's public globals, through its interface, and an object's" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-libglobals-$$
    matrix x86_64 .so "" run_x86
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a library's public globals, through its interface (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 .dll .exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a library's public globals, through its interface (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 "" "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: a library's public globals, through its interface"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "lib-globals: all passed" || echo "lib-globals: $fail failed"
[ $fail = 0 ]
