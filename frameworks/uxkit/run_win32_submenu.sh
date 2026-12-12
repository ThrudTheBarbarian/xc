#!/bin/sh
# Submenus on Win32, under Wine (test_win32_submenu.xc): nested popup HMENUs in the menu bar and a
# context menu, picks on the real queue, a submenu item's shortcut, enabling and checking.  Skips if
# wine is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-submenu: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-submenu: compiling for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_submenu.exe" "$here/test_win32_submenu.xc" -q
echo "== win32-submenu: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_submenu.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-submenu (Wine): FAIL =="; exit 1; }
echo "== win32-submenu (Wine): OK =="
