#!/bin/sh
# run_win32_window_place.sh -- where a window is on Win32 (Wine): screenFrame reads back open and
# setFrame, and openOver centres a window over its parent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-window-place: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_window_place.exe" "$here/test_win32_window_place.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_window_place.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q "^PASS" || { echo "== win32-window-place: FAIL =="; exit 1; }
echo "== win32-window-place: OK =="
