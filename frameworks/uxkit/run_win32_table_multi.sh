#!/bin/sh
# run_win32_table_multi.sh -- setAllowsMultipleSelection reaches the native list view on Win32 (Wine)
# whenever it is set.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-table-multi: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_table_multi.exe" "$here/test_win32_table_multi.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_table_multi.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q "^PASS" || { echo "== win32-table-multi: FAIL =="; exit 1; }
echo "== win32-table-multi: OK =="
