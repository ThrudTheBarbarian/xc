#!/bin/sh
# run_web_table_keys.sh -- keys at a drawn table (tableKey, then keyDown) and scrollRowToVisible on its
# own scroller, on the web (test_web_table_keys.xc), under the node rig.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-table-keys: skipped (no node on PATH) =="; exit 0; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "== web-table-keys: building test_web_table_keys for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_table_keys" "$here/test_web_table_keys.xc" -q
echo "== web-table-keys: node rig =="
out=$(node --require "$here/ux_web_node.js" "$work/test_web_table_keys.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-table-keys: FAILED =="; exit 1; }
echo "== web-table-keys: OK =="
