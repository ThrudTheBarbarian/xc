#!/bin/bash
# secret-timing.sh — outside a :constantTime function, a secret value that
# decides a branch, is an array index or is a divisor warns, -Wsecret-timing
# (#1605): tests/driver/secret-timing/timing.xc must build with exactly the
# warnings in expected.txt (line, column, what) — if, while, for, ?:, switch,
# a subscript, / and % — and none for the public index, the declassify(...)'d
# condition or the :constantTime function beside them, nor for a method that
# shares its name with one whose result is secret: (#1937); and with
# -Wno-secret-timing, none at all.
#
#   bash tests/driver/secret-timing.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-timing
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    NO_COLOR=1 "$XC" -O2 -H . -o "$W/timing" $D/timing.xc > "$W/out" 2>&1 \
        || { echo "FAIL secret-timing: $C does not build timing.xc"; head -3 "$W/out"; fail=1; continue; }
    sed 's/\x1b\[[0-9;]*m//g' "$W/out" | grep -E 'warning: a secret value (decides a branch|is an array index|is a divisor)' \
        | sed -E 's/^.*timing\.xc:([0-9]+:[0-9]+): warning: a secret value (.*), so its timing.*$/\1: \2/' > "$W/got"
    if ! diff -u $D/expected.txt "$W/got" > "$W/diff"; then
        echo "FAIL secret-timing: $C"; cat "$W/diff"; fail=1
    fi
    n=$(NO_COLOR=1 "$XC" -O2 -Wno-secret-timing -H . -o "$W/timing" $D/timing.xc 2>&1 | grep -cE 'secret value (decides a branch|is an array index|is a divisor)')
    [ "$n" = 0 ] || { echo "FAIL secret-timing: $C -Wno-secret-timing still warns $n times"; fail=1; }
done
[ $fail = 0 ] && echo "secret-timing: ok"
exit $fail
