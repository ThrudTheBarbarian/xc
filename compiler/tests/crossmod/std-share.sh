#!/bin/bash
# std-share.sh — two libraries built independently that carry the same
# standard-library file share its state with each other and the program
# (#1696): one class table, so an object made anywhere passes a cast anywhere;
# one NotificationCenter.shared(); whichever order the program links them in.
# A program that imports a file its two libraries both provide compiles
# (#1810).
#
#   arm64   built and run here (macOS arm64 host)
#   x86_64  run here on an x86-64 Linux host, else on $XTC_X86_HOST /
#           $XTC_LINUX_HOST
#   arm64-linux  run here on an arm64 Linux host, else on
#           $XTC_LINUX_ARM64_HOST
#   android run over adb when a device or emulator is up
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
matrix() {  # <target> <library extension> <runner>
    local arch=$1 ext=$2 run=$3 C d got
    for C in xcc xcc-xc; do
        [ -x "$BIN/$C" ] || continue
        for order in "LibA LibB" "LibB LibA"; do
            set -- $order
            d="$TMP/$arch-$C-$1$2"; mkdir -p "$d"
            prog $1 $2 > "$d/prog.xc"
            ( cd "$d" && "$BIN/$C" -q -A $arch -H "$(homefor $arch)" --emit-lib -o libLibA.$ext "$TMP/LibA.xc" \
              && "$BIN/$C" -q -A $arch -H "$(homefor $arch)" --emit-lib -o libLibB.$ext "$TMP/LibB.xc" \
              && "$BIN/$C" -q -A $arch -H "$(homefor $arch)" -L . -o prog prog.xc ) 2>"$d/err" \
                || { bad "$arch $C, $1 then $2: build failed"; sed 's/^/        /' "$d/err" | head -4; continue; }
            got=$($run "$d")
            [ "$got" = "$WANT" ] || { bad "$arch $C, $1 then $2:"; echo "$got" | sed 's/^/        /'; }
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
        [ $fail = $before ] && echo "PASS  arm64: two libraries share their standard-library state" ;;
    *)  echo "SKIP  arm64: needs a macOS arm64 host" ;;
esac

before=$fail
HOST=${XTC_X86_HOST:-${XTC_LINUX_HOST:-}}
if [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ]; then
    matrix x86_64 so run_native
    [ $fail = $before ] && echo "PASS  x86_64: two libraries share their standard-library state"
elif [ -n "$HOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$HOST" true 2>/dev/null; then
    matrix x86_64 so run_x86
    [ $fail = $before ] && echo "PASS  x86_64: two libraries share their standard-library state (run on $HOST)"
else
    echo "SKIP  x86_64: no x86-64 host reachable — built nothing, ran nothing"
fi

before=$fail
AHOST=${XTC_LINUX_ARM64_HOST:-}
if [ "$(uname -s)-$(uname -m)" = Linux-aarch64 ]; then
    matrix arm64-linux so run_native
    [ $fail = $before ] && echo "PASS  arm64-linux: two libraries share their standard-library state"
elif [ -n "$AHOST" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$AHOST" true 2>/dev/null; then
    matrix arm64-linux so run_a64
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

[ $fail = 0 ] && echo "std-share: ok"
exit $fail
