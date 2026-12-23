#!/bin/bash
# secret-format.sh — a secret value, or one computed from it, given to a
# formatter is a compile-time error (#1605): tests/driver/secret-format/bad.xc
# must fail to build with exactly the errors in expected.txt (line, column,
# argument, call) — a secret field read bare in a method and through an
# object, a local tainted by its initialiser, by an assignment and in a loop,
# a global, a call with a secret result, a method on a secret receiver, a
# wrapper that forwards its `...`, and String.withFormat — and nothing for the
# declassify(...)'d values beside them.
#
#   bash tests/driver/secret-format.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/secret-format
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    if NO_COLOR=1 "$XC" -q -O2 -H . -o "$W/bad" $D/bad.xc > "$W/out" 2>&1; then
        echo "FAIL secret-format: $C built bad.xc"; fail=1; continue
    fi
    sed 's/\x1b\[[0-9;]*m//g' "$W/out" | grep 'error: a secret value is formatted' \
        | sed -E 's/^.*bad\.xc:([0-9]+:[0-9]+):.*\((argument [0-9]+ of [^)]*)\).*$/\1: \2/' > "$W/got"
    if ! diff -u $D/expected.txt "$W/got" > "$W/diff"; then
        echo "FAIL secret-format: $C"; cat "$W/diff"; fail=1
    fi
done
[ $fail = 0 ] && echo "secret-format: ok"
exit $fail
