#!/bin/sh
# run_find.sh -- the `find` gate: finding text (UXFind.xc): the matcher, a find's state, a UXTextView's
# find, and the find bar (UXFindBar) and its Edit menu items (test_find.xc).  Neutral
# code: built for this machine and run; then for win64 under Wine and wasm32 under node where they are.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
"$xcc" -I "$here" "$here/test_find.xc" -o "$work/test_find" -q
out=$("$work/test_find" 2>&1) || true
printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || fail=1
if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_find.xc" -o "$work/test_find.exe" -q
    out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_find.exe 2>/dev/null | tr -d '\r') || true
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' | sed 's/^/win64: /'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_find.xc" -o "$work/find" -q
    out=$(node "$work/find.js" 2>&1) || true
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' | sed 's/^/wasm32: /'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
[ $fail = 0 ] || { echo "== find: FAILED =="; exit 1; }
echo "== find: OK =="
