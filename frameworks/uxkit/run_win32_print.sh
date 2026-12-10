#!/bin/sh
# run_win32_print.sh -- UXPrint.view on Windows: under Wine (a PDF the toolkit writes, the dialog with
# no printer), then on real Windows (UX_WIN_HOST, in its desktop session): the PDF, the dialog
# cancelled as a user would, and the picture printed through GDI to Windows' PDF printer.  The Windows
# leg skips cleanly when the host is unreachable.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_print.exe" "$here/test_win32_print.xc" -q
fail=0
if command -v wine >/dev/null 2>&1; then
    echo "== win32-print: Wine =="
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_print.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-print: Wine leg skipped (wine absent) =="
fi
host=${UX_WIN_HOST:-}
if [ -n "$host" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'echo ok' >/dev/null 2>&1; then
    echo "== win32-print: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_print.exe" 60 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS: printing a view (Win32)$' || fail=1
else
    echo "== win32-print: Windows leg skipped (no Windows host) =="
fi
[ $fail = 0 ] || { echo "== win32-print: FAILED =="; exit 1; }
echo "== win32-print: OK =="
