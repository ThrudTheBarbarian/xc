#!/bin/sh
# run_win32_appearance.sh -- UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on
# Win32 under Wine: AppsUseLightTheme set and the window told by WM_SETTINGCHANGE (put back after).
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-appearance: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_appearance.exe" "$here/test_win32_appearance.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_appearance.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q "^PASS" || { echo "== win32-appearance: FAIL =="; exit 1; }
echo "== win32-appearance: OK =="
