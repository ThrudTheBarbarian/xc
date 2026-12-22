#!/bin/bash
# class-layout.sh — a library and its clients check they share each class's
# layout (#1784), on every target this host can run.
#
#   bash tests/crossmod/class-layout.sh
#
# libClLib (cllib.xc) has two classes, Box and Other. Its interface's record
# of each gives the class's layout check, `__xcc_class_layout_<name>_<hash>`,
# which the library exports and a client that names the class refers to.
#
#   clbox    instantiates Box, subclasses it and calls its methods.
#   clother  uses only Other.
#
# Both run against the library they were built with. Then the library is
# rebuilt with Box changed (a field and a method more, -D CL_V2): clbox is
# refused when it loads, naming Box's check, and clother still runs.
#
# A class chain across two libraries: libClBase (clbase.xc) has Base, and
# libClKid (clkid.xc) has Kid, a subclass of Base. clkiduse names only Kid.
# A class's check is hashed from its own record alone, so it has one name
# whichever interface it is read from, and a client refers to the check of
# each ancestor of a class it names too: clkiduse refers to Base's. Then
# libClBase is rebuilt with Base a field larger (-D CL_V2), and clkiduse,
# with libClKid built against the old Base, is refused when it loads.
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

WANT_BOX='box 21 big 101 made 5'
WANT_OTHER='other 42'
WANT_KID='kid 43 made 53'

fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
samefiles() {  # <dir1> <dir2> <file>...
    local d1=$1 d2=$2; shift 2
    for f in "$@"; do cmp -s "$d1/$f" "$d2/$f" || return 1; done
}
matrix() {  # <target> <lib extension, with its dot, or nothing> <exe suffix> <runner>
    local arch=$1 lx=$2 ext=$3 run=$4 L A p got want
    for L in xcc xcc-xc; do
        local d="$TMP/$arch/lib-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "libClLib$lx" "$T/cllib.xc" ) 2>"$d.err" \
            || { bad "$arch: $L could not build libClLib"; sed 's/^/        /' "$d.err"; return; }
    done
    samefiles "$TMP/$arch/lib-xcc" "$TMP/$arch/lib-xcc-xc" $(ls "$TMP/$arch/lib-xcc") \
        || bad "$arch: xcc's and xcc-xc's libraries differ"
    for L in xcc xcc-xc; do
        for A in xcc xcc-xc; do
            local d="$TMP/$arch/$L-$A"
            mkdir -p "$d"; cp "$TMP/$arch/lib-$L"/* "$d/"
            for p in clbox clother; do
                ( cd "$d" && "$BIN/$A" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "$p$ext" "$T/$p.xc" ) 2>"$d/$p.err" \
                    || { bad "$arch lib=$L app=$A: $p did not build"; sed 's/^/        /' "$d/$p.err" | head -4; continue; }
                got=$($run "$d" "$p$ext" 2>&1)
                want=$WANT_BOX; [ $p = clother ] && want=$WANT_OTHER
                [ "$got" = "$want" ] || { bad "$arch lib=$L app=$A, $p:"; echo "$got" | sed 's/^/        /' | head -4; }
            done
        done
        samefiles "$TMP/$arch/$L-xcc" "$TMP/$arch/$L-xcc-xc" \
            $(cd "$TMP/$arch/$L-xcc" && ls clbox$ext clbox.* clother$ext clother.* 2>/dev/null | grep -v '\.err$') \
            || bad "$arch lib=$L: xcc's and xcc-xc's programs differ"
    done
    # Box changes in a rebuilt library; Other does not.
    local d="$TMP/$arch/xcc-xc-xcc-xc" old
    old=$(strings "$d"/libClLib* 2>/dev/null | grep -o '__xcc_class_layout_Box_[0-9a-f]*' | head -1)
    ( cd "$d" && "$BIN/xcc-xc" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -D CL_V2=1 -o "libClLib$lx" "$T/cllib.xc" ) 2>"$d/lib2.err" \
        || { bad "$arch: the changed library does not build"; sed 's/^/        /' "$d/lib2.err" | head -3; return; }
    # Wine starts a program whose import it cannot resolve (it stubs the
    # import), so win64 shows the check by the names: the old client imports
    # the old check, which the changed library no longer exports. Windows
    # refuses that pair at load (STATUS_ENTRYPOINT_NOT_FOUND, checked on
    # Windows 10).
    if [ "$arch" = win64 ]; then
        strings "$d/clbox$ext" | grep -q "$old" || bad "win64: clbox does not import Box's check ($old)"
        strings "$d"/libClLib* | grep -q "$old" && bad "win64: the changed library still exports Box's old check"
    else
        got=$($run "$d" "clbox$ext" 2>&1)
        [ "$got" = "$WANT_BOX" ] && bad "$arch: clbox ran against a library whose Box changed layout"
    fi
    got=$($run "$d" "clother$ext" 2>&1)
    [ "$got" = "$WANT_OTHER" ] || { bad "$arch: clother, which uses only Other, no longer runs against the changed library"; echo "$got" | sed 's/^/        /' | head -3; }
}

# The symbol names in files: nm's (a Mach-O export trie hides them from
# strings), and their strings (wasm, PE).
names() { { nm -a "$@" 2>/dev/null; cat "$@" | LC_ALL=C strings -a; } | LC_ALL=C grep -ao '__xcc_class_layout_[A-Za-z0-9_]*'; }
chain() {  # <target> <lib extension, with its dot, or nothing> <exe suffix> <runner>
    local arch=$1 lx=$2 ext=$3 run=$4 C d got base
    for C in xcc xcc-xc; do
        d="$TMP/$arch/chain-$C"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$C" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -o "libClBase$lx" "$T/clbase.xc" \
                  && "$BIN/$C" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -L . -o "libClKid$lx" "$T/clkid.xc" \
                  && "$BIN/$C" -A "$arch" -H "$(homefor "$arch")" -q -L . -o "clkiduse$ext" "$T/clkiduse.xc" ) 2>"$d.err" \
            || { bad "$arch: $C could not build the class chain"; sed 's/^/        /' "$d.err" | head -4; return; }
        got=$($run "$d" "clkiduse$ext" 2>&1)
        [ "$got" = "$WANT_KID" ] || { bad "$arch $C, clkiduse:"; echo "$got" | sed 's/^/        /' | head -4; }
    done
    samefiles "$TMP/$arch/chain-xcc" "$TMP/$arch/chain-xcc-xc" $(ls "$TMP/$arch/chain-xcc") \
        || bad "$arch: xcc's and xcc-xc's class-chain builds differ"
    d="$TMP/$arch/chain-xcc-xc"
    base=$(names "$d"/libClBase* | grep -o '__xcc_class_layout_Base_[0-9a-f]*' | head -1)
    [ -n "$base" ] || { bad "$arch: libClBase defines no check for Base"; return; }
    names "$d"/clkiduse* | grep -q "$base" || bad "$arch: clkiduse does not refer to Base's check ($base), Kid's parent"
    ( cd "$d" && "$BIN/xcc-xc" --emit-lib -A "$arch" -H "$(homefor "$arch")" -q -D CL_V2=1 -o "libClBase$lx" "$T/clbase.xc" ) 2>"$d/base2.err" \
        || { bad "$arch: the changed libClBase does not build"; sed 's/^/        /' "$d/base2.err" | head -3; return; }
    if [ "$arch" = win64 ]; then
        names "$d"/libClBase* | grep -q "$base" && bad "win64: the changed libClBase still exports Base's old check"
    else
        got=$($run "$d" "clkiduse$ext" 2>&1)
        [ "$got" = "$WANT_KID" ] && bad "$arch: clkiduse ran against a libClBase whose Base changed layout"
    fi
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
        chain arm64 .dylib "" run_native
        [ $fail = $before ] && echo "PASS  arm64: a library's class layouts, checked at load" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    RD=/tmp/xc-classlayout-$$
    matrix x86_64 .so "" run_x86
    chain x86_64 .so "" run_x86
    ssh "$HOST" "rm -rf $RD" </dev/null
    [ $fail = $before ] && echo "PASS  x86_64: a library's class layouts, checked at load (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
if command -v wine >/dev/null 2>&1; then
    matrix win64 .dll .exe run_wine
    chain win64 .dll .exe run_wine
    [ $fail = $before ] && echo "PASS  win64: a library's class layouts, checked at load (under wine)"
else
    echo "SKIP  win64: no wine"
fi

before=$fail
if command -v node >/dev/null 2>&1; then
    matrix wasm32 "" "" run_node
    chain wasm32 "" "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: a library's class layouts, checked at load"
else
    echo "SKIP  wasm32: no node"
fi

[ $fail = 0 ] && echo "class-layout: all passed" || echo "class-layout: $fail failed"
[ $fail = 0 ]
