#!/bin/sh
# run_win32_sensitive.sh -- the `win32-sensitive` gate: UXTextField/UXTextView.setSensitive on Win32,
# under Wine: no undo of sensitive text, never on the input tap, and wipe().  Skips without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v wine >/dev/null 2>&1 || { echo "== win32-sensitive: skipped (wine absent) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_sensitive.exe" "$here/test_win32_sensitive.xc" -q
(cd "$work" && WINEPREFIX=${WINEPREFIX:-$HOME/.wine-gates} WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_sensitive.exe >"$work/out.txt" 2>/dev/null) || true
cat "$work/out.txt" | tr -d '\r'
grep -aq '^PASS' "$work/out.txt" || { echo "== win32-sensitive: FAILED =="; exit 1; }
echo "== win32-sensitive: OK =="
