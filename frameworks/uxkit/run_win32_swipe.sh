#!/bin/sh
# run_win32_swipe.sh -- a table row's swipe actions on Windows as the row's context menu
# (test_win32_swipe.xc), under Wine; skips cleanly without it.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-swipe: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-swipe: compiling test_win32_swipe for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_swipe.exe" "$here/test_win32_swipe.xc" -q
echo "== win32-swipe: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_swipe.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-swipe: FAIL =="; exit 1; }
echo "== win32-swipe: OK =="
