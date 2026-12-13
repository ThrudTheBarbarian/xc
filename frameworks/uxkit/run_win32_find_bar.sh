#!/bin/sh
# run_win32_find_bar.sh -- UXFindBar on Win32 under Wine, with keys through the real queue: typing in
# its native field finds as it goes, Return and Shift-Return step through the matches in a native
# text view, Escape hides the bar and clears the find (test_win32_find_bar.xc).  Skips without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-find-bar: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_find_bar.exe" "$here/test_win32_find_bar.xc" -q
out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_win32_find_bar.exe 2>/dev/null | tr -d '\r') || true
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== win32-find-bar: FAILED =="; exit 1; }
echo "== win32-find-bar: OK =="
