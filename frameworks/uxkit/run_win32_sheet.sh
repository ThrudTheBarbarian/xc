#!/bin/sh
# run_win32_sheet.sh -- UXWindow.openSheet on Windows (test_win32_sheet.xc): an owned window, centred,
# its parent disabled while it is open; under Wine, skipping cleanly without it.  The same test runs on
# real Windows with tools/win_desktop_run.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-sheet: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-sheet: compiling test_win32_sheet for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_sheet.exe" "$here/test_win32_sheet.xc" -q
echo "== win32-sheet: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_sheet.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-sheet: FAIL =="; exit 1; }
echo "== win32-sheet: OK =="
