#!/bin/sh
# run_parts.sh -- the `parts` gate: documents with live parts (UXParts), read from a message's HTML and
# written back, their MIME parts and plain text, and parts inserted and edited (test_parts.xc).  Neutral
# code: built for this machine and run; then for win64 under Wine and wasm32 under node where they are.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
"$xcc" -I "$here" "$here/test_parts.xc" -o "$work/test_parts" -q
out=$("$work/test_parts" 2>&1) || true
printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || fail=1
if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_parts.xc" -o "$work/test_parts.exe" -q
    out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_parts.exe 2>/dev/null | tr -d '\r') || true
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' | sed 's/^/win64: /'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_parts.xc" -o "$work/parts" -q
    out=$(node "$work/parts.js" 2>&1) || true
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' | sed 's/^/wasm32: /'
    printf '%s\n' "$out" | grep -q '^PASS' || fail=1
fi
[ $fail = 0 ] || { echo "== parts: FAILED =="; exit 1; }
echo "== parts: OK =="
