#!/bin/sh
# run_win32_vector_aa.sh -- UXPainter's sub-pixel fills and strokes on Win32: under Wine (geometry),
# and on real Windows (UX_WIN_HOST, in its desktop session), where GDI+ antialiases the edges.
# Wine's built-in gdiplus does not antialias, so its leg notes that and checks the geometry only.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_vector_aa.exe" "$here/test_win32_vector_aa.xc" -q
fail=0
if command -v wine >/dev/null 2>&1; then
    echo "== win32-vector-aa: Wine =="
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_vector_aa.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-vector-aa: Wine leg skipped (wine absent) =="
fi
host=${UX_WIN_HOST:-}
if [ -n "$host" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'echo ok' >/dev/null 2>&1; then
    echo "== win32-vector-aa: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_vector_aa.exe" 60 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS: UXPainter discs, segments and strokes on Win32$' || fail=1
else
    echo "== win32-vector-aa: Windows leg skipped (no Windows host) =="
fi
[ $fail = 0 ] || { echo "== win32-vector-aa: FAILED =="; exit 1; }
echo "== win32-vector-aa: OK =="
