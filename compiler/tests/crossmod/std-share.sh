#!/bin/bash
# std-share.sh — two libraries built independently that carry the same
# standard-library file share its state with each other and the program
# (#1696): one class table, so an object made anywhere passes a cast anywhere;
# one NotificationCenter.shared(); whichever order the program links them in.
# A program that imports a file its two libraries both provide compiles
# (#1810). Each target runs again with a C object merged into LibB
# (-Wl,<obj>): the merge must leave the shared state's GOT loads as they are,
# or that library binds them to its own copy.
#
#   arm64   built and run here (macOS arm64 host)
#   x86_64  run here on an x86-64 Linux host, else on $XTC_X86_HOST /
#           $XTC_LINUX_HOST
#   arm64-linux  run here on an arm64 Linux host, else on
#           $XTC_LINUX_ARM64_HOST
#   android run over adb when a device or emulator is up
#   win64   built here, run under Wine, and on $XTC_WIN64_HOST (a Windows
#           host over ssh) when set
#   wasm32  run under node: each library binds the shared state to the
#           program's copy when the loader places it
#
#   bash tests/crossmod/std-share.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
. "$T/row-home.sh"
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
cat > "$TMP/LibA.xc" <<'XC'
#import "NotificationCenter.xc"
bool aIsMap(Object* o) { return (Map* ?)o != nil; }
Object* aMake(void) { return new Map(); }
Object* aCenter(void) { return NotificationCenter.shared(); }
XC
cat > "$TMP/LibB.xc" <<'XC'
#import "NotificationCenter.xc"
bool bIsMap(Object* o) { return (Map* ?)o != nil; }
Object* bMake(void) { return new Map(); }
Object* bCenter(void) { return NotificationCenter.shared(); }
XC
prog() {  # <first> <second>
    printf '#import "Stdio.xc"\n#import "NotificationCenter.xc"\n#import <%s>\n#import <%s>\n' "$1" "$2"
    cat <<'XC'
i32 main(void)
{
    Map* m = new Map();
    Object* a = aMake();
    Object* b = bMake();
    Stdio.printf("casts %d%d%d %d%d%d\n", aIsMap(m) ? 1 : 0, bIsMap(m) ? 1 : 0, aIsMap(b) ? 1 : 0,
                 bIsMap(a) ? 1 : 0, ((Map* ?)a != nil) ? 1 : 0, ((Map* ?)b != nil) ? 1 : 0);
    Object* c = NotificationCenter.shared();
    Stdio.printf("centers %d%d\n", c == aCenter() ? 1 : 0, c == bCenter() ? 1 : 0);
    return 0;
}
XC
}
WANT=$'casts 111 111\ncenters 11'
# A C object for <target>, in $TMP; nothing when clang cannot make one.
CLANG=$(command -v /opt/homebrew/opt/llvm/bin/clang || command -v clang)
cobj() {  # <target>
    local t o="$TMP/cobj-$1.o"
    case "$1" in
        arm64) t=arm64-apple-macos11 ;;
        x86_64) t=x86_64-linux-gnu ;;
        arm64-linux|android) t=aarch64-linux-gnu ;;
        *) return 0 ;;
    esac
    [ -f "$o" ] || { printf 'int c_twice(int a) { return a * 2; }\n' > "$TMP/cobj.c" \
        && "$CLANG" --target=$t -ffreestanding -fPIC -O2 -c "$TMP/cobj.c" -o "$o" 2>/dev/null; } || return 0
    echo "$o"
}
matrix() {  # <target> <library extension> <runner> [with a C object in LibB]
    local arch=$1 ext=$2 run=$3 C d got ob="" tag=""
    local exe=prog; [ $arch = win64 ] && exe=prog.exe
    if [ -n "${4:-}" ]; then
        ob=$(cobj $arch)
        [ -n "$ob" ] || { echo "SKIP  $arch: no clang for its C object"; return; }
        ob="-Wl,$ob"; tag=" (LibB with a C object)"
    fi
    for C in xcc xcc-xc; do
        [ -x "$BIN/$C" ] || continue
        # The other driver merges no ELF object (it refuses them, see
        # tests/driver/elf-arm64-objects.sh): only macOS takes it there.
        [ -n "$ob" ] && [ $C = xcc ] && [ $arch != arm64 ] && continue
        for order in "LibA LibB" "LibB LibA"; do
            set -- $order
            d="$TMP/$arch-$C-$1$2${4:+-obj}"; mkdir -p "$d"
            prog $1 $2 > "$d/prog.xc"
            ( cd "$d" && "$BIN/$C" -q -A $arch -H "$(homefor $arch)" --emit-lib -o libLibA${ext:+.$ext} "$TMP/LibA.xc" \
              && "$BIN/$C" -q -A $arch -H "$(homefor $arch)" --emit-lib -o libLibB${ext:+.$ext} "$TMP/LibB.xc" $ob \
              && "$BIN/$C" -q -A $arch -H "$(homefor $arch)" -L . -o $exe prog.xc ) 2>"$d/err" \
                || { bad "$arch $C, $1 then $2$tag: build failed"; sed 's/^/        /' "$d/err" | head -4; continue; }
            got=$($run "$d")
            [ "$got" = "$WANT" ] || { bad "$arch $C, $1 then $2$tag:"; echo "$got" | sed 's/^/        /'; }
        done
    done
}
run_native() { ( cd "$1" && LD_LIBRARY_PATH=. ./prog ); }
run_x86() {
    local rd=/tmp/xc-stdshare-$$
    ssh "$HOST" "rm -rf $rd && mkdir -p $rd" </dev/null
    scp -q "$1/prog" "$1"/libLib*.so "$(rowlib x86_64)" "$HOST:$rd/"
    ssh "$HOST" "cd $rd && LD_LIBRARY_PATH=. ./prog; rm -rf $rd" </dev/null
}
run_a64() {
    local rd=/tmp/xc-stdshare-a64-$$
    ssh "$AHOST" "rm -rf $rd && mkdir -p $rd" </dev/null
    scp -q "$1/prog" "$1"/libLib*.so "$(rowlib arm64-linux)" "$AHOST:$rd/"
    ssh "$AHOST" "cd $rd && LD_LIBRARY_PATH=. ./prog; rm -rf $rd" </dev/null
}

before=$fail
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        matrix arm64 dylib run_native
        matrix arm64 dylib run_native obj
        [ $fail = $before ] && echo "PASS  arm64: two libraries share their standard-library state" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then
    matrix x86_64 so run_native
    matrix x86_64 so run_native obj
    [ $fail = $before ] && echo "PASS  x86_64: two libraries share their standard-library state"
elif [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    matrix x86_64 so run_x86
    matrix x86_64 so run_x86 obj
    [ $fail = $before ] && echo "PASS  x86_64: two libraries share their standard-library state (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
AHOST=${XTC_LINUX_ARM64_HOST:-}
if [ "$(uname -s)-$(uname -m)" = Linux-aarch64 ]; then
    matrix arm64-linux so run_native
    matrix arm64-linux so run_native obj
    [ $fail = $before ] && echo "PASS  arm64-linux: two libraries share their standard-library state"
elif [ -n "$AHOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$AHOST" true 2>/dev/null; then
    matrix arm64-linux so run_a64
    matrix arm64-linux so run_a64 obj
    [ $fail = $before ] && echo "PASS  arm64-linux: two libraries share their standard-library state (run on $AHOST)"
else
    echo "SKIP  arm64-linux: no arm64 Linux host reachable — built nothing, ran nothing"
fi

before=$fail
: "${ANDROID_HOME:=$HOME/Library/Android/sdk}"
ADB="$ANDROID_HOME/platform-tools/adb"
run_adb() {
    local rd=/data/local/tmp/xc-stdshare-$$
    "$ADB" shell "rm -rf $rd && mkdir -p $rd" </dev/null >/dev/null
    "$ADB" push "$1/prog" "$1"/libLib*.so "$(rowlib android)" "$rd/" >/dev/null 2>&1
    "$ADB" shell "cd $rd && LD_LIBRARY_PATH=. ./prog; rm -rf $rd" </dev/null 2>&1 | tr -d '\r'
}
if [ -x "$ADB" ] && "$ADB" get-state 2>/dev/null | grep -q device; then
    matrix android so run_adb
    [ $fail = $before ] && echo "PASS  android: two libraries share their standard-library state (over adb)"
else
    echo "SKIP  android: no device or emulator up — built nothing, ran nothing"
fi

# win64: each library binds its uses of the shared state, in its entry
# point, to the copy the program imports (#1696). Run under Wine, and on a
# Windows host over ssh when XTC_WIN64_HOST names one.
before=$fail
run_wine() { ( cd "$1" && WINEDLLOVERRIDES="winedbg.exe=d" WINEDEBUG=-all wine ./prog.exe 2>/dev/null | tr -d '\r' ); }
WHOST=${XTC_WIN64_HOST:-}
run_win() {
    local rd="xc-stdshare-$$"
    ssh "$WHOST" "Remove-Item -Recurse -Force -ErrorAction SilentlyContinue \$env:TEMP\\$rd; New-Item -ItemType Directory \$env:TEMP\\$rd | Out-Null" </dev/null >/dev/null
    scp -q "$1/prog.exe" "$1"/*.dll "$WHOST:AppData/Local/Temp/$rd/"
    ssh "$WHOST" "cd \$env:TEMP\\$rd; ./prog.exe; cd ..; Remove-Item -Recurse -Force $rd" </dev/null 2>&1 | tr -d '\r'
}
if ! rowok win64; then
    echo "SKIP  win64: this host cannot build the win64 libRuntime"
elif command -v wine >/dev/null 2>&1; then
    export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-gates}"
    matrix win64 dll run_wine
    [ $fail = $before ] && echo "PASS  win64: two libraries share their standard-library state (under wine)"
    if [ -n "$WHOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$WHOST" "echo ok" >/dev/null 2>&1; then
        before=$fail
        matrix win64 dll run_win
        [ $fail = $before ] && echo "PASS  win64: two libraries share their standard-library state (on $WHOST)"
    fi
else
    echo "SKIP  win64: no wine — built nothing, ran nothing"
fi

before=$fail
run_node() { ( cd "$1" && perl -e 'alarm 60; exec @ARGV' node prog.js ); }
if command -v node >/dev/null 2>&1; then
    matrix wasm32 "" run_node
    [ $fail = $before ] && echo "PASS  wasm32: two libraries share their standard-library state (under node)"
else
    echo "SKIP  wasm32: no node — built nothing, ran nothing"
fi

[ $fail = 0 ] && echo "std-share: ok"
exit $fail
