#!/bin/sh
# run_htmltext.sh -- UXHTMLText (styled text as HTML and back), built for this machine and for wasm32
# (under node, when it is on PATH).  No window: it is text in, text out.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== htmltext: native =="
"$xcc" -I "$here" "$here/test_htmltext.xc" -o "$work/test_htmltext" -q
out=$("$work/test_htmltext")
printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== htmltext: FAIL =="; exit 1; }
if command -v node >/dev/null; then
    echo "== htmltext: wasm32 =="
    "$xcc" -A wasm32 -I "$here" "$here/test_htmltext.xc" -o "$work/test_htmltext_w" -q
    out=$(node "$work/test_htmltext_w.js")
    printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
    printf '%s\n' "$out" | grep -q '^PASS' || { echo "== htmltext: FAIL (wasm32) =="; exit 1; }
fi
echo "== htmltext: OK =="
