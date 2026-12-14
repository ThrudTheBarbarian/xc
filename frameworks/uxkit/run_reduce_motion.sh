#!/bin/sh
# run_reduce_motion.sh -- the `reduce-motion` gate: UXAccessibility.prefersReducedMotion with no
# platform underneath (test_reduce_motion.xc): the override, and the notification once per change.
# Natively, then win64 under Wine and wasm32 under node where they are present.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
"$xcc" -I "$here" "$here/test_reduce_motion.xc" -o "$work/t" -q 2>/dev/null
out=$("$work/t" 2>&1) || true
echo "$out" | tail -1
echo "$out" | grep -q "^PASS" || fail=1
if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_reduce_motion.xc" -o "$work/t.exe" -q 2>/dev/null
    out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 40 wine t.exe 2>/dev/null | tr -d '\r') || true
    echo "win64: $(echo "$out" | tail -1)"
    echo "$out" | grep -q "^PASS" || fail=1
fi
if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_reduce_motion.xc" -o "$work/tw" -q 2>/dev/null
    out=$(node "$work/tw.js" 2>&1) || true
    echo "wasm32: $(echo "$out" | tail -1)"
    echo "$out" | grep -q "^PASS" || fail=1
fi
[ $fail = 0 ] || { echo "== reduce-motion: FAILED =="; exit 1; }
echo "== reduce-motion: OK =="
