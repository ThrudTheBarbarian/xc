#!/bin/sh
# run_win32_tokenfield.sh -- UXTokenField on Windows (test_win32_tokenfield.xc), the typing in the native
# EDIT, under Wine; skips cleanly without it.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-tokenfield: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-tokenfield: compiling test_win32_tokenfield for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_tokenfield.exe" "$here/test_win32_tokenfield.xc" -q
echo "== win32-tokenfield: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_tokenfield.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-tokenfield: FAIL =="; exit 1; }
echo "== win32-tokenfield: OK =="
