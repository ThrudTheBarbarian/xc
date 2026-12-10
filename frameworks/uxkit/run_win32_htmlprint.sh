#!/bin/sh
# run_win32_htmlprint.sh -- UXPrint.html on Windows: under Wine (no WebView2: it says it cannot print),
# then on real Windows (UX_WIN_HOST, in its desktop session), through WebView2: a page saved as a PDF
# with its cid: image asked of the provider, the print dialog cancelled as a user would, and a printer
# that is not there.  The Windows leg skips cleanly when the host is unreachable.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_htmlprint.exe" "$here/test_win32_htmlprint.xc" -q
fail=0
if command -v wine >/dev/null 2>&1; then
    echo "== win32-htmlprint: Wine =="
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_htmlprint.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-htmlprint: Wine leg skipped (wine absent) =="
fi
host=${UX_WIN_HOST:-}
if [ -n "$host" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'echo ok' >/dev/null 2>&1; then
    echo "== win32-htmlprint: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_htmlprint.exe" 120 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS: printing a page (Win32)$' || fail=1
else
    echo "== win32-htmlprint: Windows leg skipped (no Windows host) =="
fi
[ $fail = 0 ] || { echo "== win32-htmlprint: FAILED =="; exit 1; }
echo "== win32-htmlprint: OK =="
