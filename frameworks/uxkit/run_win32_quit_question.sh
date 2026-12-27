#!/bin/sh
# run_win32_quit_question.sh -- may the app quit now? On Win32 under Wine (test_quit_question.xc):
# the last window's close and WM_QUERYENDSESSION ask applicationShouldQuit.  Skips without Wine.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v wine >/dev/null 2>&1 || { echo "== win32-quit-question: skipped (wine absent) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/t.exe" "$here/test_quit_question.xc" -q
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine t.exe 2>/dev/null | tr -d '\r')
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-quit-question: FAIL =="; exit 1; }
echo "== win32-quit-question: OK =="
