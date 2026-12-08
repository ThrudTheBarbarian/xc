#!/bin/sh
# run_web_accessibility.sh -- UXView accessibility on the web: the items for the page's ARIA layer and
# the live region, as the node rig records them.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-accessibility: skipped (no node on PATH) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== web-accessibility: building test_web_accessibility for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_accessibility" "$here/test_web_accessibility.xc" -q 2>/dev/null
out=$(node --require "$here/ux_web_node.js" "$work/test_web_accessibility.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-accessibility: FAILED =="; exit 1; }
echo "== web-accessibility: OK =="
