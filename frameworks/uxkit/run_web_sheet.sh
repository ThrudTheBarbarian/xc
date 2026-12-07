#!/bin/sh
# run_web_sheet.sh — UXWindow.openSheet on the web driver, under Node with the recording canvas rig
# (ux_web_node.js).  Skips cleanly when node is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-sheet: skipped (no node on PATH) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== web-sheet: building test_web_sheet for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_sheet" "$here/test_web_sheet.xc" -q 2>/dev/null

echo "== web-sheet: running under node + the recording rig =="
out=$(node --require "$here/ux_web_node.js" "$work/test_web_sheet.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-sheet: FAILED =="; exit 1; }
echo "== web-sheet: OK =="
