#!/bin/sh
# run_win32_textview_doc.sh -- a text view laid out in a document, on Windows: its content height follows
# its text and width, and read-only it refuses the user's typing while the app's changes go in.  Under
# Wine, then on real Windows (UX_WIN_HOST, in its desktop session); that leg skips cleanly when the
# host is unreachable.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A win64 -I "$here" -o "$work/test_win32_textview_doc.exe" "$here/test_win32_textview_doc.xc" -q
fail=0
if command -v wine >/dev/null 2>&1; then
    echo "== win32-textview-doc: Wine =="
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_textview_doc.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== win32-textview-doc: Wine leg skipped (wine absent) =="
fi
host=${UX_WIN_HOST:-}
if [ -n "$host" ] && ssh -o ConnectTimeout=8 -o BatchMode=yes "$host" 'echo ok' >/dev/null 2>&1; then
    echo "== win32-textview-doc: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_textview_doc.exe" 60 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS: a text view in a document (Win32)$' || fail=1
else
    echo "== win32-textview-doc: Windows leg skipped (no Windows host) =="
fi
[ $fail = 0 ] || { echo "== win32-textview-doc: FAILED =="; exit 1; }
echo "== win32-textview-doc: OK =="
