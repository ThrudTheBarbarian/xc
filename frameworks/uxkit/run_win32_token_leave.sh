#!/bin/sh
# run_win32_token_leave.sh — the `win32-token-leave` gate: a token field commits its typed text when
# the focus leaves it (EN_KILLFOCUS), under Wine.  Skips cleanly without wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-token-leave: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-token-leave: compiling for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_token_leave.exe" "$here/test_win32_token_leave.xc" -q
echo "== win32-token-leave: launching under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_token_leave.exe 2>/dev/null | tr -d '\r')
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-token-leave (Wine): FAIL =="; exit 1; }
echo "== win32-token-leave (Wine): OK =="
