#!/bin/sh
# run_win32_table_columns.sh — the `win32-table-columns` gate: a table whose column fits shows no horizontal
# scroll bar, and a reload keeps its columns, under Wine.  Skips cleanly without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-table-columns: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-table-columns: compiling for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_table_columns.exe" "$here/test_win32_table_columns.xc" -q
echo "== win32-table-columns: launching under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_table_columns.exe 2>/dev/null | tr -d '\r')
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-table-columns (Wine): FAIL =="; exit 1; }
echo "== win32-table-columns (Wine): OK =="
