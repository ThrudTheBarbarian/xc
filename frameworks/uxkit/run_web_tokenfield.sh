#!/bin/sh
# run_web_tokenfield.sh — UXTokenField on the web driver, under Node with the recording canvas rig
# (ux_web_node.js).  Skips cleanly when node is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-tokenfield: skipped (no node on PATH) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== web-tokenfield: building test_web_tokenfield for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_tokenfield" "$here/test_web_tokenfield.xc" -q 2>/dev/null

echo "== web-tokenfield: running under node + the recording rig =="
out=$(node --require "$here/ux_web_node.js" "$work/test_web_tokenfield.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-tokenfield: FAILED =="; exit 1; }
echo "== web-tokenfield: OK =="
