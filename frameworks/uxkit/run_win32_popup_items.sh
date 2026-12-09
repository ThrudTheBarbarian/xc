#!/bin/sh
# run_win32_popup_items.sh — the `win32-popup-items` gate: a native popup (combo box) whose items change
# after it was first shown gets them, under Wine.  Skips cleanly without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-popup-items: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-popup-items: compiling for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_popup_items.exe" "$here/test_win32_popup_items.xc" -q
echo "== win32-popup-items: launching under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_popup_items.exe 2>/dev/null | tr -d '\r')
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-popup-items (Wine): FAIL =="; exit 1; }
echo "== win32-popup-items (Wine): OK =="
