#!/bin/bash
# secret-extern.sh — secrets and C functions, and secret: in a library's
# interface (#1605). tests/driver/secret-extern/extern.xc must compile with
# exactly the warnings in expected.txt: secret: on a C function's result, a
# secret pointer and a secret number passed where a C function's parameter is
# not secret:, and a secret in a C variadic tail; none for the C parameter
# declared secret:, the declassify(...)'d values or the formatter; and with
# -Wno-secret-copy, none at all. Then a library whose function takes a
# secret: parameter and whose other returns a secret: result: its interface
# says both, and a program built against it passes a secret to the first
# without a warning (an xc function, the parameter secret) and is warned
# when the second's result goes into a plain local.
#
#   bash tests/driver/secret-extern.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-extern
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) EXT=dylib; ARCH=arm64 ;;
    Linux-x86_64) EXT=so; ARCH=x86_64 ;;
    *) EXT=""; ARCH="" ;;
esac
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL secret-extern: $*"; fail=1; }
norm() { sed 's/\x1b\[[0-9;]*m//g' | grep 'warning: ' | sed -E 's/^.*\.xc:([0-9]+:[0-9]+): warning: /\1: /'; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    NO_COLOR=1 "$XC" -O2 -H . -S -o "$W/e.s" $D/extern.xc > "$W/out" 2>&1 \
        || { FAIL "$C does not compile extern.xc"; head -3 "$W/out"; continue; }
    norm < "$W/out" > "$W/got"
    diff -u $D/expected.txt "$W/got" > "$W/diff" || { FAIL "$C"; cat "$W/diff"; }
    n=$(NO_COLOR=1 "$XC" -O2 -Wno-secret-copy -H . -S -o "$W/e.s" $D/extern.xc 2>&1 | grep -c 'warning: ')
    [ "$n" = 0 ] || FAIL "$C -Wno-secret-copy still warns $n times"
    [ -n "$EXT" ] || continue
    L="$W/3p/seclib/$ARCH"; mkdir -p "$L"
    printf 'u32 mix(secret: u8* key, u32 n) { u32 s = 0; for (u32 i = 0; i < n; i++) s = s + (u32)key[i]; return declassify(s); }\nsecret: u32 pick(void) { return (u32)7; }\n' > "$W/seclib.xc"
    "$XC" -q --emit-lib -o "$L/libseclib.$EXT" "$W/seclib.xc" > "$W/lib.log" 2>&1 \
        || { FAIL "$C: the library does not build"; head -3 "$W/lib.log"; continue; }
    strings "$L/libseclib.$EXT" | grep -q '"secret":true' || FAIL "$C: the interface does not mark mix's parameter secret"
    strings "$L/libseclib.$EXT" | grep -q '"secretResult":true' || FAIL "$C: the interface does not mark pick's result secret"
    printf '#import <seclib>\ni32 main(void)\n    {\n    secret: u8* k = new u8[4];\n    u32 r = mix(k, (u32)4);\n    u32 p = pick();\n    return (i32)(r + declassify(p));\n    }\n' > "$W/client.xc"
    NO_COLOR=1 XCC_3P="$W/3p" "$XC" -O2 -H . -S -o "$W/c.s" "$W/client.xc" > "$W/cout" 2>&1 \
        || { FAIL "$C: the client does not compile"; head -3 "$W/cout"; continue; }
    norm < "$W/cout" > "$W/cgot"
    printf "6:13: a secret value is copied into 'p', which is not secret; declare it secret: or write declassify(...) around the value\n" > "$W/cwant"
    diff -u "$W/cwant" "$W/cgot" > "$W/cdiff" || { FAIL "$C: the client's warnings"; cat "$W/cdiff"; }
done
[ $fail = 0 ] && echo "secret-extern: ok"
exit $fail
