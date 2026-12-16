#!/bin/bash
# arm64-label-names.sh — an arm64 `.L` label is file-scoped and the label
# counter restarts in every function, so each label carries its function's
# name as it is, `$` included. tests/fixtures/label_names_per_function.xc has
# two functions whose rotated chain walk puts the exit copies behind a label
# of its own (arm64 Linux and Android rotate the loop; macOS does not), and
# `Foo$bar_baz` beside `Foo_bar$baz`. For each arm64 row:
#
#   1. it builds (a duplicate label fails in the assembler);
#   2. no `.L` label is defined twice in the assembly;
#   3. on the Linux rows, both functions take that path;
#   4. the two drivers write the same assembly;
#
# and the macOS build prints the fixture's expected output.
#
#   bash tests/driver/arm64-label-names.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$([ "$(uname -s)" = Darwin ] && echo osx || echo linux)
REF=${REF:-bin/$PLAT/xcc}; XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/fixtures/label_names_per_function
W=$(mktemp -d /tmp/arm64-label-names.XXXX)
trap 'rm -rf "$W"' EXIT
fail=0

for A in arm64-linux android arm64; do
    for C in "$REF" "$XC"; do
        n=$(basename "$C")
        if ! "$C" -q -A "$A" -S -o "$W/$A.$n.s" "$F.xc" 2> "$W/err"; then
            echo "FAIL $n -A $A: -S"; head -5 "$W/err"; fail=1; continue
        fi
        if ! "$C" -q -A "$A" -o "$W/$A.$n.bin" "$F.xc" 2> "$W/err"; then
            echo "FAIL $n -A $A: build"; head -5 "$W/err"; fail=1
        fi
        d=$(grep -o '^\.L[^:]*:' "$W/$A.$n.s" | sort | uniq -d | head -3)
        [ -z "$d" ] || { echo "FAIL $n -A $A: labels defined twice:" $d; fail=1; }
        if [ "$A" != arm64 ]; then
            for fn in under above; do
                grep -q "^\.LTree\\\$${fn}_pc_[0-9]*:" "$W/$A.$n.s" \
                    || { echo "FAIL $n -A $A: Tree\$$fn has no split exit copies (the case is not covered)"; fail=1; }
            done
        fi
    done
    if [ -f "$W/$A.xcc.s" ] && ! cmp -s "$W/$A.xcc.s" "$W/$A.xcc-xc.s"; then
        echo "FAIL -A $A: the drivers write different assembly"; fail=1
    fi
done

if [ "$PLAT" = osx ]; then
    for C in "$REF" "$XC"; do
        n=$(basename "$C")
        if "$C" -q -o "$W/p.$n" "$F.xc" 2> "$W/err"; then
            "$W/p.$n" > "$W/out.$n" 2>&1
            cmp -s "$W/out.$n" "$F.expected.out" || { echo "FAIL $n: output differs"; diff "$F.expected.out" "$W/out.$n" | head -6; fail=1; }
        else
            echo "FAIL $n: build"; head -5 "$W/err"; fail=1
        fi
    done
fi

[ $fail = 0 ] && echo "arm64-label-names: PASS"
exit $fail
