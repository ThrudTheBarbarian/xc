#!/bin/sh
# run_format_panels.sh -- the `format-panels` gate: a Format menu's Show Fonts and Show Colours (UXFormatPanels.xc):
# what the pickers open on, the choice applied to a selection, the menu items (test_format_panels.xc).  Neutral
# code: built for this machine and run; then for win64 under Wine and wasm32 under node where they are.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
"$xcc" -I "$here" "$here/test_format_panels.xc" -o "$work/test_format_panels" -q
out=$("$work/test_format_panels" 2>&1) || true
printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || fail=1
if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_format_panels.xc" -o "$work/test_format_panels.exe" -q
    out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_format_panels.exe 2>/dev/null | tr -d '\r') || true
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' | sed 's/^/win64: /'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_format_panels.xc" -o "$work/format_panels" -q
    out=$(node "$work/format_panels.js" 2>&1) || true
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' | sed 's/^/wasm32: /'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
[ $fail = 0 ] || { echo "== format-panels: FAILED =="; exit 1; }
echo "== format-panels: OK =="
