#!/bin/sh
# run_web_readonly_field.sh -- a read-only field where UXKit draws it (the web driver under node): typing
# and Backspace change nothing; editable again, they do.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-readonly-field: skipped (no node on PATH) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== web-readonly-field: building test_web_readonly_field for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_readonly_field" "$here/test_web_readonly_field.xc" -q 2>/dev/null
out=$(node --require "$here/ux_web_node.js" "$work/test_web_readonly_field.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-readonly-field: FAILED =="; exit 1; }
echo "== web-readonly-field: OK =="
