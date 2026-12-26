#!/bin/bash
# secret-copy.sh — a secret number copied where it is not secret warns,
# -Wsecret-copy (#1605): tests/driver/secret-copy/copy.xc must build with
# exactly the warnings in expected.txt (line, column, where it went) — a
# secret field into a plain one, a secret parameter returned from a function
# whose result is not secret, a secret into a plain local, global, array
# element, field and parameter, and the bound of a loop that runs in parallel
# (named as that, not as the call it becomes) — and none for the copies into secret homes
# beside them, the pointer alias, or the declassify(...)'d value; and with
# -Wno-secret-copy, none at all.
#
#   bash tests/driver/secret-copy.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-copy
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    NO_COLOR=1 "$XC" -O2 -H . -o "$W/copy" $D/copy.xc > "$W/out" 2>&1 \
        || { echo "FAIL secret-copy: $C does not build copy.xc"; head -3 "$W/out"; fail=1; continue; }
    sed 's/\x1b\[[0-9;]*m//g' "$W/out" | grep 'warning: a secret value is copied into ' \
        | sed -E 's/^.*copy\.xc:([0-9]+:[0-9]+): warning: a secret value is copied into (.*), which is not secret.*$/\1: \2/' > "$W/got"
    if ! diff -u $D/expected.txt "$W/got" > "$W/diff"; then
        echo "FAIL secret-copy: $C"; cat "$W/diff"; fail=1
    fi
    n=$(NO_COLOR=1 "$XC" -O2 -Wno-secret-copy -H . -o "$W/copy" $D/copy.xc 2>&1 | grep -c 'secret value is copied')
    [ "$n" = 0 ] || { echo "FAIL secret-copy: $C -Wno-secret-copy still warns $n times"; fail=1; }
done
[ $fail = 0 ] && echo "secret-copy: ok"
exit $fail
