#!/bin/sh
# run_toolbar_sheet.sh -- UXToolbar customisation: the headless model test (test_toolbar_customize.xc),
# then the drawn sheet (test_toolbar_sheet.xc) on win64 under Wine.  The same sheet elsewhere:
# run_appkit_toolbar_customize.sh (with AppKit's own palette), sh run_gtk_linux.sh test_toolbar_sheet,
# run_web_toolbar_sheet.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
"$xcc" -I "$here" "$here/test_toolbar_customize.xc" -o "$work/test_toolbar_customize" -q
out=$("$work/test_toolbar_customize" 2>&1) || true
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' && echo "== toolbar-customize (model): OK ==" || { echo "== toolbar-customize (model): FAILED =="; fail=1; }
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_toolbar_sheet.exe" "$here/test_toolbar_sheet.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_toolbar_sheet.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== toolbar-sheet (Win32, Wine): OK ==" || { echo "== toolbar-sheet (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== toolbar-sheet (Win32): skipped (no wine) =="
fi
exit $fail
