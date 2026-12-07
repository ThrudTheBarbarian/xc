#!/bin/sh
# run_win32_toolbar_search.sh -- UXToolbar's search field on the native ToolbarWindow32
# (test_win32_toolbar_search.xc), under Wine; skips cleanly without it.  The same test passes on real
# Windows (tools/win_desktop_run.sh), where it also checks the cue banner Wine's EDIT does not keep.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
if ! command -v wine >/dev/null 2>&1; then echo "== win32-toolbar-search: skipped (wine absent) =="; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== win32-toolbar-search: compiling test_win32_toolbar_search for win64 =="
"$xcc" -A win64 -I "$here" -o "$work/test_win32_toolbar_search.exe" "$here/test_win32_toolbar_search.xc" -q
echo "== win32-toolbar-search: running under Wine =="
got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine test_win32_toolbar_search.exe 2>/dev/null)
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== win32-toolbar-search: FAIL =="; exit 1; }
echo "== win32-toolbar-search: OK =="
