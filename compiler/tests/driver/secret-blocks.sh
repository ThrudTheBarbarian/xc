#!/bin/bash
# secret-blocks.sh — blocks that capture a secret (#1605). In
# tests/driver/secret-blocks/blocks.xc a block literal that captures a secret
# is a secret value: the program must build with exactly the warnings in
# expected.txt (the block stored into a plain local, and passed to a
# parameter that is not secret:), none for the block that captures only a
# plain value, the secret: block local or the secret: block parameter, and
# none at all with -Wno-secret-copy; it must print what the blocks compute;
# and every block class that holds a secret capture wipes it in its dealloc
# (a call to Memory$wipe there), while the one with a plain capture does not.
#
#   bash tests/driver/secret-blocks.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-blocks
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL secret-blocks: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    NO_COLOR=1 "$XC" -O2 -H . -o "$W/b" $D/blocks.xc > "$W/out" 2>&1 \
        || { FAIL "$C does not build blocks.xc"; head -3 "$W/out"; continue; }
    sed 's/\x1b\[[0-9;]*m//g' "$W/out" | grep 'warning: ' \
        | sed -E 's/^.*blocks\.xc:([0-9]+:[0-9]+): warning: /\1: /' > "$W/got"
    diff -u $D/expected.txt "$W/got" > "$W/diff" || { FAIL "$C"; cat "$W/diff"; }
    out=$("$W/b" | tr '\n' ' ')
    [ "$out" = "7 3 8 9 " ] || FAIL "$C printed '$out', want '7 3 8 9 '"
    n=$(NO_COLOR=1 "$XC" -O2 -Wno-secret-copy -H . -o "$W/b" $D/blocks.xc 2>&1 | grep -c 'warning: ')
    [ "$n" = 0 ] || FAIL "$C -Wno-secret-copy still warns $n times"
    [ "$(uname -m)" = arm64 ] || continue
    "$XC" -q -O2 -A arm64 -H . -S -o "$W/b.s" $D/blocks.xc > /dev/null 2>&1 || { FAIL "$C: -S"; continue; }
    # Each block class's dealloc: wipes, one per class.
    awk '/^_BlkImpl[^ ]*\$dealloc:/{name=$0; w=0; f=1; next} f&&/^    ret/{print name, w; f=0} f&&/Memory\$wipe/{w=1}' "$W/b.s" > "$W/deallocs"
    wiped=$(awk '$2==1' "$W/deallocs" | wc -l | tr -d ' ')
    plain=$(awk '$2==0' "$W/deallocs" | wc -l | tr -d ' ')
    [ "$wiped" = 3 ] || FAIL "$C: $wiped block classes wipe a capture in their dealloc, want 3"
    [ "$plain" -le 1 ] || FAIL "$C: $plain block deallocs without a wipe, want at most 1 (the plain capture)"
done
[ $fail = 0 ] && echo "secret-blocks: ok"
exit $fail
