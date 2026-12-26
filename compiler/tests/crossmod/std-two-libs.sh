#!/bin/bash
# std-two-libs.sh — two libraries built independently that both carry a
# standard-library file (#1696). A program that links both used to get two
# copies in silence, whatever their sources. Where the copies' declarations
# differ in more than bodies, the program's link is now refused, naming the
# difference; where they differ only in bodies (or not at all) it still links,
# as before (arm64 macOS).
#
#   libLibA  built from this tree's standard library
#   libLibB  built independently, from a copy whose Map.xc differs by
#            nothing, by a method body, or by a method's signature
#
#   bash tests/crossmod/std-two-libs.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"
case "$(uname -s)-$(uname -m)" in Darwin-arm64) ;; *) echo "std-two-libs: SKIP (arm64 macOS only)"; exit 0 ;; esac
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
printf 'u32 aCount(void) { Map* m = new Map(); m.set((Hashable*)String.withCString("a"), (Object*)String.withCString("1")); return m.count(); }\n' > "$TMP/LibA.xc"
printf 'u32 bCount(void) { Map* m = new Map(); m.set((Hashable*)String.withCString("b"), (Object*)String.withCString("2")); return m.count() + (u32)1; }\n' > "$TMP/LibB.xc"
printf '#import "Stdio.xc"\n#import <LibA>\n#import <LibB>\ni32 main(void) { Stdio.printf("%%u %%u\\n", aCount(), bCount()); return 0; }\n' > "$TMP/prog.xc"
WANT="1 2"
MSG="xcc: error: libLibB.dylib and libLibA.dylib were built from different Map.xc, and Map.isEmpty's signature differs from libLibA.dylib's, so a program cannot link both: rebuild them with the same xcc"
for kind in same body signature; do
    o="$TMP/other-$kind"; mkdir -p "$o"; cp -R "$ROOT/support" "$o/support"
    mkdir -p "$o/support/crypto" && cp -R "$ROOT/../frameworks/crypto/lib" "$o/support/crypto/lib"
    m="$o/support/generic/lib/Map.xc"
    case $kind in
        body)      perl -0pi -e 's/return _count == \(u32\)0;/u32 n = _count;\n        return n == (u32)0;/' "$m" ;;
        signature) perl -0pi -e 's/bool isEmpty\(void\)\n        \{\n        return _count == \(u32\)0;/u8 isEmpty(void)\n        {\n        return _count == (u32)0 ? (u8)1 : (u8)0;/' "$m" ;;
    esac
    [ $kind != same ] && cmp -s "$m" "$ROOT/support/generic/lib/Map.xc" && { bad "$kind: the edit did not apply"; continue; }
    first=
    for L in xcc xcc-xc; do
        [ -x "$BIN/$L" ] || continue
        d="$TMP/$kind-$L"; mkdir -p "$d"
        ( cd "$d" && "$BIN/$L" -q -H "$ROOT" --emit-lib -o libLibA.dylib "$TMP/LibA.xc" ) || { bad "$kind: $L could not build libLibA"; continue; }
        # libLibB from the copy, as stdstate.sh builds its library.
        ( cd "$d" && "$BIN/$L" -q -H "$o" --emit-lib -o libLibB.dylib "$TMP/LibB.xc" ) || { bad "$kind: $L could not build libLibB"; continue; }
        if [ $kind = signature ]; then
            ( cd "$d" && "$BIN/$L" -q -H "$ROOT" -L . -o prog "$TMP/prog.xc" ) 2>"$d/err" && bad "signature: $L linked both libraries"
            grep -qxF "$MSG" "$d/err" || { bad "signature: $L did not say why it refused:"; sed 's/^/        /' "$d/err"; }
            [ -e "$d/prog" ] && bad "signature: $L wrote a program it refused"
            [ -z "$first" ] && first=$(cat "$d/err") || [ "$(cat "$d/err")" = "$first" ] || bad "signature: the refusals differ"
            continue
        fi
        ( cd "$d" && "$BIN/$L" -q -H "$ROOT" -L . -o prog "$TMP/prog.xc" ) 2>"$d/err" \
            || { bad "$kind: $L refused two libraries whose Map differs only in bodies"; sed 's/^/        /' "$d/err"; continue; }
        got=$(cd "$d" && ./prog)
        [ "$got" = "$WANT" ] || bad "$kind, $L: got '$got', want '$WANT'"
    done
done
[ $fail = 0 ] && echo "std-two-libs: ok"
exit $fail
