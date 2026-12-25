#!/bin/bash
# secret-coder.sh — a secret given to a Coder encode method other than
# encodeSecret warns, -Wsecret-copy (#1605, part 5): those methods archive
# their value in the clear. tests/driver/secret-coder/coder.xc must build
# with exactly the warnings in expected.txt (a secret object to encodeObject,
# a secret number to encodeU32), none for encodeSecret or a declassified
# value, and none at all with -Wno-secret-copy.
#
#   bash tests/driver/secret-coder.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-coder
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    NO_COLOR=1 "$XC" -O2 -H . -o "$W/c" $D/coder.xc > "$W/out" 2>&1 \
        || { echo "FAIL secret-coder: $C does not build coder.xc"; head -3 "$W/out"; fail=1; continue; }
    sed 's/\x1b\[[0-9;]*m//g' "$W/out" | grep 'warning: ' \
        | sed -E 's/^.*coder\.xc:([0-9]+:[0-9]+): warning: /\1: /' > "$W/got"
    diff -u $D/expected.txt "$W/got" > "$W/diff" || { echo "FAIL secret-coder: $C"; cat "$W/diff"; fail=1; }
    n=$(NO_COLOR=1 "$XC" -O2 -Wno-secret-copy -H . -o "$W/c" $D/coder.xc 2>&1 | grep -c 'warning: ')
    [ "$n" = 0 ] || { echo "FAIL secret-coder: $C -Wno-secret-copy still warns $n times"; fail=1; }
done
[ $fail = 0 ] && echo "secret-coder: ok"
exit $fail
