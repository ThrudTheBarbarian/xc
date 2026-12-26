#!/bin/sh
# run_win32_choicesheet.sh -- UXChoiceSheet on Win32 (a pop-up menu at the anchor) under Wine
# (test_win32_choicesheet.xc).  Skips without Wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v wine >/dev/null 2>&1 || { echo "== win32-choicesheet: skipped (wine absent) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/t.exe" "$here/test_win32_choicesheet.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine t.exe 2>/dev/null | tr -d '\r')
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-choicesheet: FAIL =="; exit 1; }
echo "== win32-choicesheet: OK =="
