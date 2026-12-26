#!/bin/sh
# run_win32_textlinks.sh -- links in a read-only native RichEdit, under Wine: a click on one reaches
# the delegate, a click on plain text or a drag does not (textlinks_body.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-textlinks: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-textlinks: compiling for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_textlinks.exe" "$here/test_win32_textlinks.xc" -q
echo "== win32-textlinks: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 180 wine test_win32_textlinks.exe 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-textlinks: FAIL =="; exit 1; }
echo "== win32-textlinks: OK =="
