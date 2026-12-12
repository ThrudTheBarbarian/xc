#!/bin/sh
# run_win32_diagram.sh -- UXDiagramView on Win32 under Wine (test_diagram_view.xc -D DG_WIN32).
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v wine >/dev/null 2>&1 || { echo "== win32-diagram: skipped (wine absent) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -D DG_WIN32 -o "$work/test_diagram_view.exe" "$here/test_diagram_view.xc" -q
(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_diagram_view.exe >"$work/out.txt" 2>/dev/null) || true
tr -d '\r' < "$work/out.txt"
grep -aq '^PASS' "$work/out.txt" || { echo "== win32-diagram: FAILED =="; exit 1; }
echo "== win32-diagram: OK =="
