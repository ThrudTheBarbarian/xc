#!/bin/bash
# redefinition.sh — a client that redefines a class an imported library
# declares is refused, and the message names that library (#1697).
#
#   bash tests/crossmod/redefinition.sh
#
# The class came from the library's interface, not from a file, so the
# message said "previously defined at (null):0" or "<imported>:0".
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) A=arm64 EXT=dylib ;;
    Linux-x86_64) A=x86_64 EXT=so ;;
    *) echo "SKIP  redefinition: needs a macOS arm64 or Linux x86-64 host"; exit 0 ;;
esac
WANT="error: Redefinition of class 'RdLib' (declared by libRdLib.$EXT)"
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
for C in xcc xcc-xc; do
    d="$TMP/$C"; mkdir -p "$d"
    ( cd "$d" && "$BIN/$C" --emit-lib -A $A -H "$ROOT" -q -o "libRdLib.$EXT" "$T/rdlib.xc" ) 2>"$d/err1" \
        || { bad "$C could not build the library"; sed 's/^/        /' "$d/err1"; continue; }
    ( cd "$d" && "$BIN/$C" -A $A -H "$ROOT" -q -L . -o rdclient "$T/rdclient.xc" ) 2>"$d/err2" \
        && bad "$C built a program that redefines the library's class"
    sed 's/\x1b\[[0-9;]*m//g' "$d/err2" | grep -qF "$WANT" \
        || { bad "$C did not name the library:"; sed 's/^/        /' "$d/err2"; }
done
cmp -s "$TMP/xcc/err2" "$TMP/xcc-xc/err2" || bad "the two compilers' messages differ"
[ $fail = 0 ] && echo "redefinition: all passed" || echo "redefinition: $fail failed"
[ $fail = 0 ]
