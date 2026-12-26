#!/bin/sh
# run_web_realloc.sh -- UXLibc's realloc on wasm32 (UXKit's own, over the generated allocator), under
# node.  Skips without node.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
command -v node >/dev/null || { echo "== web-realloc: skipped (no node) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -A wasm32 -I "$here" "$here/test_web_realloc.xc" -o "$work/t" -q
out=$(node "$work/t.js")
printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)' || true
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== web-realloc: FAIL =="; exit 1; }
echo "== web-realloc: OK =="
