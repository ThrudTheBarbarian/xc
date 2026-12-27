#!/bin/bash
# access-lib.sh — access levels across a library boundary (#943). libAccLib
# (acclib.xc) has a member at each level; built with --emit-lib, its
# interface carries an "access" key for each non-public member and keeps
# private and internal fields in the layout.
#
#   accclient.xc   what a client may use: public members, a readonly field
#                  read, and a subclass using the protected field and method
#                  and adding its own field after the library's private ones
#   six clients    each naming one thing it may not: a private field (with
#                  the getter to use), a private method, an internal field
#                  and method, a protected field from outside the subclass
#                  chain, and a write to the readonly field
#
# Library and client each built with xcc and xcc-xc, every pair, on the host:
# arm64 macOS or x86-64 Linux.
#
#   bash tests/crossmod/access-lib.sh
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/bin/$XC_PLAT"; [ -d "$BIN" ] || BIN="$ROOT/bin/linux"
T="$ROOT/tests/crossmod"
XCCS=${XCCS:-"xcc xcc-xc"}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) ARCH=arm64;  LX=.dylib ;;
    Linux-x86_64) ARCH=x86_64; LX=.so ;;
    *) echo "SKIP  access-lib: needs an arm64 macOS or x86-64 Linux host"; exit 0 ;;
esac

WANT='raw 10 10 reads 2 label 77 via 40 hook 38 plabel 77'
fail=0
bad() { echo "FAIL  $*"; fail=$((fail+1)); }
limit() { perl -e 'alarm 60; exec @ARGV' "$@"; }

# name | body of main | the error it must give
NEG='private_field|Stdio.printf("%lu\n", m._raw);|'"'"'_raw'"'"' is private to '"'"'Meter'"'"'; use its getter '"'"'raw()'"'"'
private_method|Stdio.printf("%lu\n", m.secretTwice());|'"'"'secretTwice'"'"' is private to '"'"'Meter'"'"'
internal_field|Stdio.printf("%lu\n", m.cal);|'"'"'cal'"'"' is internal to the module that defines '"'"'Meter'"'"'
internal_method|Stdio.printf("%lu\n", m.calibrated());|'"'"'calibrated'"'"' is internal to the module that defines '"'"'Meter'"'"'
protected_field|Stdio.printf("%lu\n", m.scale);|'"'"'scale'"'"' is protected in '"'"'Meter'"'"': only '"'"'Meter'"'"' and its subclasses use it
readonly_write|m.reads = (u32)1;|'"'"'reads'"'"' is readonly: only '"'"'Meter'"'"' writes it'

for L in $XCCS; do
    d="$TMP/lib-$L"; mkdir -p "$d"
    ( cd "$d" && "$BIN/$L" --emit-lib -A "$ARCH" -H "$ROOT" -q -o "libAccLib$LX" "$T/acclib.xc" ) 2>"$d.err" \
        || { bad "$L could not build libAccLib"; sed 's/^/        /' "$d.err" | head -4; continue; }
done
for L in $XCCS; do
    for A in $XCCS; do
        d="$TMP/$L-$A"; mkdir -p "$d"; cp "$TMP/lib-$L"/* "$d/" 2>/dev/null || continue
        ( cd "$d" && "$BIN/$A" -A "$ARCH" -H "$ROOT" -q -L . -o accclient "$T/accclient.xc" ) 2>"$d/err" \
            || { bad "lib=$L app=$A: accclient did not build"; sed 's/^/        /' "$d/err" | head -4; continue; }
        got=$( cd "$d" && LD_LIBRARY_PATH=. limit ./accclient 2>&1 )
        [ "$got" = "$WANT" ] || { bad "lib=$L app=$A: got '$got'"; }
        while IFS='|' read -r name body want; do
            printf '#import "Stdio.xc"\n#import <AccLib>\ni32 main(void)\n{\n    Meter* m = new Meter();\n    %s\n    return 0;\n}\n' "$body" > "$d/$name.xc"
            if ( cd "$d" && "$BIN/$A" -A "$ARCH" -H "$ROOT" -q -L . -o "$name" "$name.xc" ) > "$d/$name.out" 2>&1; then
                bad "lib=$L app=$A: $name was accepted"
            elif ! grep -qF -- "$want" "$d/$name.out"; then
                bad "lib=$L app=$A: $name: $(head -2 "$d/$name.out" | tr '\n' ' ')"
            fi
        done <<< "$NEG"
    done
done
[ $fail = 0 ] && echo "PASS  access-lib: every level across a library boundary"
exit $((fail > 0))
