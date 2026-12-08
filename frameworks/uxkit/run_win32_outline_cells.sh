#!/bin/sh
# run_win32_outline_cells.sh -- UXOutlineView's custom cell views on the native SysTreeView32
# (test_win32_outline_cells.xc), under Wine; skips cleanly without it.  The same test runs on real
# Windows with tools/win_desktop_run.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-outline-cells: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-outline-cells: compiling test_win32_outline_cells for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_outline_cells.exe" "$here/test_win32_outline_cells.xc" -q
echo "== win32-outline-cells: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_outline_cells.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-outline-cells: FAIL =="; exit 1; }
echo "== win32-outline-cells: OK =="
