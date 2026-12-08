#!/bin/sh
# run_win32_window_frame.sh -- the `win32-window-frame` gate: UXWindow.setFrame on Win32 (SetWindowPos),
# under Wine: the content is laid out again at the new size.  Skips without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v wine >/dev/null 2>&1 || { echo "== win32-window-frame: skipped (wine absent) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_window_frame.exe" -D FRAME_WIN32 "$here/test_window_frame.xc" -q
(cd "$work" && WINEPREFIX=${WINEPREFIX:-$HOME/.wine-gates} WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_window_frame.exe >"$work/out.txt" 2>/dev/null) || true
cat "$work/out.txt" | tr -d '\r'
grep -aq '^PASS' "$work/out.txt" || { echo "== win32-window-frame: FAILED =="; exit 1; }
echo "== win32-window-frame: OK =="
