#!/bin/sh
# run_web_controls.sh -- the `web-controls` gate: controls whose page side only a real browser runs,
# in headless Chrome's worker run loop (cross-origin isolated): the search field's and the text
# field's <input> (keys, selection in code points), the token field's and the table's context menus
# (Shift-F10; the separator and the disabled item as drawn), Command/Control B, I and U with the
# format bar, and Command/Control C and V reaching a view the toolkit draws as Edit roles.
# tools/web_controls.html plays the user (test_web_controls.xc).  Needs a compiler whose wasm32 loader
# has xccPost (XCC_WORKER, default the in-tree bin/osx/xcc-xc); skips cleanly without one or Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
# The in-tree compilers find their OWN support tree (loader, libraries) only through XCC_HOME until
# compiler 593: run from here they would otherwise fall back to the installed one.
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-controls: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-controls: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-controls: building test_web_controls for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_controls" "$here/test_web_controls.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_controls.js" || { echo "== web-controls: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_controls.html" "$work/"
port=8981
pkill -f "coi_server.py $port" 2>/dev/null || true
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-controls: headless Chrome =="
( "$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_controls.html?v=$$" >/dev/null 2>&1 & )
for i in $(seq 1 60); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PAGE-FAIL" && { echo "== web-controls: FAILED =="; exit 1; }
echo "$out" | grep -q "^PASS" || { echo "== web-controls: FAILED =="; exit 1; }
echo "== web-controls: OK =="
