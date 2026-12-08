#!/bin/sh
# run_uxrsc.sh -- JSON forms: the placement rules (test_rsclayout), the compiler and its round trip
# (test_uxrsc: compile, write, read back, decompile, compile again to the same bytes, and the errors),
# natively and on wasm32; a form loaded on the web driver under node and laid out again at its sizes
# (test_rsc_rules_load); then the uxrsc tool itself on tests/uxrsc/*.rsc.json.  The tree's Foundation
# (JSONSource) is used: XCC_HOME points at this tree's compiler unless set.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== uxrsc: building =="
"$xcc" -I "$here" "$here/test_rsclayout.xc" -o "$work/layout" -q
"$xcc" -I "$here" "$here/test_uxrsc.xc" -o "$work/uxrsc_test" -q
"$xcc" -I "$here" "$here/tools/uxrsc.xc" -o "$work/uxrsc" -q
fail=0
for t in layout uxrsc_test; do
    out=$("$work/$t" "$here/tests/uxrsc/pairing.rsc.json")
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
done
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_rsclayout.xc" -o "$work/layoutw" -q
    node "$work/layoutw.js" | grep -q '^PASS' && echo "  ok   the rules on wasm32" || { echo "  FAIL the rules on wasm32"; fail=1; }
fi
if command -v node >/dev/null 2>&1; then
    # loaded on a real driver (the web driver under node): the rules again, at its sizes
    "$xcc" -A wasm32 -I "$here" "$here/test_rsc_rules_load.xc" -o "$work/load" -q
    out=$(node --require "$here/ux_web_node.js" "$work/load.js")
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
    # string keys (UXStrings) and form properties (UXFormProperties)
    "$xcc" -A wasm32 -I "$here" "$here/test_rsc_strings.xc" -o "$work/strings" -q
    out=$(node --require "$here/ux_web_node.js" "$work/strings.js")
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
for f in "$here"/tests/uxrsc/*.rsc.json; do
    b=$(basename "$f" .rsc.json)
    if "$work/uxrsc" compile "$f" -o "$work/$b.rsc" && "$work/uxrsc" decompile "$work/$b.rsc" -o "$work/$b.back.json" &&
       "$work/uxrsc" compile "$work/$b.back.json" -o "$work/$b.back.rsc" && cmp -s "$work/$b.rsc" "$work/$b.back.rsc"; then
        echo "  ok   uxrsc: $b compiles, decompiles and compiles again to the same bytes"
    else
        echo "  FAIL uxrsc: $b"; fail=1
    fi
done
[ $fail = 0 ] || { echo "== uxrsc: FAIL =="; exit 1; }
echo "== uxrsc: OK =="
