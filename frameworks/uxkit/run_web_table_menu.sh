#!/bin/sh
# run_web_table_menu.sh -- a table row's context menu on the web, where the table is drawn
# (test_web_table_menu.xc), under the node rig: the page gets the row's menu, and the pick comes back once.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-table-menu: skipped (no node on PATH) =="; exit 0; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "== web-table-menu: building test_web_table_menu for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_table_menu" "$here/test_web_table_menu.xc" -q
echo "== web-table-menu: node rig =="
out=$(node --require "$here/ux_web_node.js" "$work/test_web_table_menu.js")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-table-menu: FAILED =="; exit 1; }
echo "== web-table-menu: OK =="
