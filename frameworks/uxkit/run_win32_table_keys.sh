#!/bin/sh
# run_win32_table_keys.sh -- keys at a native table and outline on Windows, and scrollRowToVisible
# (test_win32_table_keys.xc), under Wine; skips cleanly without it.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-table-keys: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-table-keys: compiling test_win32_table_keys for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_table_keys.exe" "$here/test_win32_table_keys.xc" -q
echo "== win32-table-keys: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_table_keys.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-table-keys: FAIL =="; exit 1; }
echo "== win32-table-keys: OK =="
