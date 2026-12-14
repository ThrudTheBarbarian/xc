#!/bin/sh
# run_web_appearance.sh -- UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on the
# web driver under node: dark at start (UX_TEST_DARK=1), then the page's changes through the ring.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-appearance: skipped (no node on PATH) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== web-appearance: building test_web_appearance for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_appearance" "$here/test_web_appearance.xc" -q 2>/dev/null
out=$(UX_TEST_DARK=1 UX_TEST_MOTION=1 node --require "$here/ux_web_node.js" "$work/test_web_appearance.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-appearance: FAILED =="; exit 1; }
echo "== web-appearance: OK =="
