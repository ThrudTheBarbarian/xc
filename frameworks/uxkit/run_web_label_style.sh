#!/bin/sh
# run_web_label_style.sh -- UXLabel.setWraps and setTextStyle where the backend draws labels itself:
# the web driver under node and its recording rig (which text it drew, where, at what size).
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-label-style: skipped (no node on PATH) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== web-label-style: building test_web_label_style for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_label_style" "$here/test_web_label_style.xc" -q 2>/dev/null
out=$(UX_TEST_LANGUAGES=pt-BR,en node --require "$here/ux_web_node.js" "$work/test_web_label_style.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-label-style: FAILED =="; exit 1; }
echo "== web-label-style: OK =="
