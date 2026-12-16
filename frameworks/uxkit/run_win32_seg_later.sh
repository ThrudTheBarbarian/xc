#!/bin/sh
# run_win32_seg_later.sh -- a segmented control filled after it was shown, on Win32 (Wine): its native
# toolbar gets the new buttons on the next display pass.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-seg-later: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/t.exe" "$here/test_win32_seg_later.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine t.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q "^PASS" || { echo "== win32-seg-later: FAIL =="; exit 1; }
echo "== win32-seg-later: OK =="
