#!/bin/sh
# run_win32_readonly_text.sh -- UXTextField.setEditable on Win32 (Wine): the EDIT is read-only
# (EM_SETREADONLY) and editable again, set after it exists.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-readonly-text: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/t.exe" "$here/test_win32_readonly_text.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine t.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q "^PASS" || { echo "== win32-readonly-text: FAIL =="; exit 1; }
echo "== win32-readonly-text: OK =="
