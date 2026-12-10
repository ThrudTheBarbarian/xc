#!/bin/sh
# run_win32_clipboard.sh -- UXPasteboard.general() is the system clipboard on Win32 (Wine): text both
# ways through the Clipboard API, and its sequence number as the change count.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-clipboard: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_clipboard.exe" "$here/test_win32_clipboard.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_clipboard.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q "^PASS" || { echo "== win32-clipboard: FAIL =="; exit 1; }
echo "== win32-clipboard: OK =="
