#!/bin/sh
# run_win32_format_panels.sh -- Show Fonts and Show Colours on Win32 (test_win32_format_panels.xc):
# the menu items open the real ChooseFont and ChooseColor on the focused text view's selection, a
# hook answers each dialog, and the choice must be on the selection.  Under Wine; skips if wine is
# absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-format-panels: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_format_panels.exe" "$here/test_win32_format_panels.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 90 wine test_win32_format_panels.exe 2>/dev/null | tr -d '\r') || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-format-panels (Wine): FAILED =="; exit 1; }
echo "== win32-format-panels (Wine): OK =="
