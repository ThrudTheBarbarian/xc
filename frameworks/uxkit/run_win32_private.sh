#!/bin/sh
# run_win32_private.sh — the `win32-private` gate: UXWindow.setPrivate sets the window's display affinity
# and clears it (test_win32_private.xc), under Wine.  Skips without Wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-private: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-private: compiling for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_private.exe" "$here/test_win32_private.xc" -q
echo "== win32-private: launching under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 45 wine test_win32_private.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-private: FAIL =="; exit 1; }
echo "== win32-private: OK =="
