#!/bin/bash
# getter-in-target.sh — an assignment target that reads a field through its
# getter warns, the `getter-in-target` warning (#2134). Only the last step of an
# assignment target is written; `bx.p` in `bx.p.a = 1` is a read and calls the
# getter `p()`, so the write lands in what it returns. tests/driver/
# getter-in-target/warn.xc must build with exactly the warnings in
# expected.txt (none for a plain read, a direct write of `p`, or a setter),
# and prints where the writes went. tests/driver/getter-in-target/switch.xc
# warns by default and is silent with -Wno-getter-in-target, same output
# either way. Both compilers.
#
#   bash tests/driver/getter-in-target.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/getter-in-target
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
plain() { sed 's/\x1b\[[0-9;]*m//g' "$1"; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    NO_COLOR=1 "$XC" -O2 -H . -o "$W/warn" $D/warn.xc > "$W/out" 2>&1 \
        || { echo "FAIL getter-in-target: $C does not build warn.xc"; head -3 "$W/out"; fail=1; continue; }
    plain "$W/out" | grep 'warning: ' \
        | sed -E 's/^.*warn\.xc:([0-9]+:[0-9]+): warning: /\1: /' > "$W/got"
    diff -u $D/expected.txt "$W/got" || { echo "FAIL getter-in-target: $C warn.xc warnings"; fail=1; }
    got=$(NO_COLOR=1 "$W/warn" 2>&1)
    [ "$got" = "0 3 0 5 4 9 3" ] || { echo "FAIL getter-in-target: $C warn.xc printed '$got'"; fail=1; }
    # The switch: on by default, silent under -Wno-getter-in-target.
    NO_COLOR=1 "$XC" -O2 -H . -o "$W/sw1" $D/switch.xc > "$W/sw1.out" 2>&1 \
        || { echo "FAIL getter-in-target: $C does not build switch.xc"; fail=1; continue; }
    n=$(plain "$W/sw1.out" | grep -c 'warning: ')
    [ "$n" = 1 ] || { echo "FAIL getter-in-target: $C switch.xc warns $n times by default, want 1"; fail=1; }
    NO_COLOR=1 "$XC" -O2 -H . -Wno-getter-in-target -o "$W/sw2" $D/switch.xc > "$W/sw2.out" 2>&1 \
        || { echo "FAIL getter-in-target: $C does not build switch.xc with -Wno-getter-in-target"; fail=1; continue; }
    n=$(plain "$W/sw2.out" | grep -c 'warning: ')
    [ "$n" = 0 ] || { echo "FAIL getter-in-target: $C -Wno-getter-in-target still warns $n times"; fail=1; }
    a=$("$W/sw1"); b=$("$W/sw2")
    [ "$a" = "0 7" ] && [ "$b" = "0 7" ] || { echo "FAIL getter-in-target: $C switch.xc printed '$a' / '$b', want '0 7'"; fail=1; }
done
[ "$fail" = 0 ] && echo "getter-in-target: ok"
exit $fail
