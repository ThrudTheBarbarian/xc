#!/bin/bash
# std-share.sh — two libraries built independently that carry the same
# standard-library file share its state with each other and the program
# (#1696, arm64 macOS): one class table, so an object made anywhere passes a
# cast anywhere; one NotificationCenter.shared(); whichever order the program
# links them in. A program that imports a file its two libraries both provide
# compiles (#1810).
#
#   bash tests/crossmod/std-share.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"
case "$(uname -s)-$(uname -m)" in Darwin-arm64) ;; *) echo "std-share: SKIP (arm64 macOS only)"; exit 0 ;; esac
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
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
for C in xcc xcc-xc; do
    [ -x "$BIN/$C" ] || continue
    for order in "LibA LibB" "LibB LibA"; do
        set -- $order
        d="$TMP/$C-$1$2"; mkdir -p "$d"
        prog $1 $2 > "$d/prog.xc"
        ( cd "$d" && "$BIN/$C" -q -H "$ROOT" --emit-lib -o libLibA.dylib "$TMP/LibA.xc" \
          && "$BIN/$C" -q -H "$ROOT" --emit-lib -o libLibB.dylib "$TMP/LibB.xc" \
          && "$BIN/$C" -q -H "$ROOT" -L . -o prog prog.xc ) 2>"$d/err" \
            || { bad "$C, $1 then $2: build failed"; sed 's/^/        /' "$d/err" | head -4; continue; }
        got=$(cd "$d" && ./prog)
        [ "$got" = "$WANT" ] || { bad "$C, $1 then $2:"; echo "$got" | sed 's/^/        /'; }
    done
done
[ $fail = 0 ] && echo "std-share: ok"
exit $fail
