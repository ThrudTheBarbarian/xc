#!/bin/sh
# run_web_field_placeholder.sh -- a field's placeholder on the page's <input> while the field is edited, in
# a real browser's worker run loop (headless Chrome, cross-origin isolated): shown and dimmed while empty,
# hidden when typed into, back when cleared, changed by setPlaceholder while editing, and on a secure
# field (test_web_field_placeholder.xc, checked by tools/web_field_placeholder.html).  Needs a compiler
# whose wasm32 loader has xccPost (XCC_WORKER, default the in-tree bin/osx/xcc-xc); skips cleanly
# without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-field-placeholder: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-field-placeholder: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-field-placeholder: building test_web_field_placeholder for wasm32 =="
if ! "$xcc" -A wasm32 -I "$here" -o "$work/test_web_field_placeholder" "$here/test_web_field_placeholder.xc" -q; then
  echo "== web-field-placeholder: FAILED (build) =="; rm -rf "$work"; exit 1
fi
grep -q xccPost "$work/test_web_field_placeholder.js" || { echo "== web-field-placeholder: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_field_placeholder.html" "$work/"
port=8974
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
CHR=
# Chrome is stopped by its own process id, never by a pattern
trap 'kill $SRV 2>/dev/null; [ -n "$CHR" ] && kill $CHR 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-field-placeholder: headless Chrome =="
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_field_placeholder.html?v=$$" >/dev/null 2>&1 &
CHR=$!
for i in $(seq 1 60); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-field-placeholder: FAILED =="; exit 1; }
echo "== web-field-placeholder: OK =="
