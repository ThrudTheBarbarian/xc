#!/bin/sh
# run_win32_toolbar_live.sh -- an inline UXToolbar and a UXFormatBar on Win32 driven by real clicks (posted
# WM_LBUTTONDOWN/UP, test_win32_toolbar_live.xc): under Wine, then on real Windows (UX_WIN_HOST, in its desktop
# session).  Each skips cleanly when Wine or the host is absent.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_toolbar_live.exe" "$here/test_win32_toolbar_live.xc" -q
fail=0
if command -v wine >/dev/null 2>&1; then
    echo "== win32-toolbar-live: Wine =="
    got=$(WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 60 wine "$work/test_win32_toolbar_live.exe" 2>/dev/null | tr -d '\r') || true
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-toolbar-live: Wine skipped (wine absent) =="
fi
if [ -n "${UX_WIN_HOST:-}" ] && ssh -o BatchMode=yes -o ConnectTimeout=5 "$UX_WIN_HOST" 'echo ok' >/dev/null 2>&1; then
    echo "== win32-toolbar-live: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_toolbar_live.exe" 60 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-toolbar-live: real Windows skipped (no host) =="
fi
[ $fail = 0 ] && echo "== win32-toolbar-live: OK ==" || { echo "== win32-toolbar-live: FAILED =="; exit 1; }
