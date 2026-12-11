#!/bin/sh
# run_win32_accessibility.sh -- UXView's accessibility on Windows, read back through Active
# Accessibility as a screen reader reads it: under Wine, then on real Windows (UX_WIN_HOST, in its
# desktop session), where the announcement must also be taken by UI Automation.  The Windows leg
# skips cleanly when the host is unreachable.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_accessibility.exe" "$here/test_win32_accessibility.xc" -q
fail=0
if command -v wine >/dev/null 2>&1; then
    echo "== win32-accessibility: Wine =="
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_accessibility.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-accessibility: Wine leg skipped (wine absent) =="
fi
host=${UX_WIN_HOST:-}
if [ -n "$host" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'echo ok' >/dev/null 2>&1; then
    echo "== win32-accessibility: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_accessibility.exe" 60 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS: accessibility (Win32)$' || fail=1
else
    echo "== win32-accessibility: Windows leg skipped (no Windows host) =="
fi
[ $fail = 0 ] || { echo "== win32-accessibility: FAILED =="; exit 1; }
echo "== win32-accessibility: OK =="
