#!/bin/sh
# run_web_scripted_drag.sh -- whole drags from presses a test makes up, in headless Chrome on the worker run
# loop (test_web_scripted_drag.xc, scripted_drag_body.xc, tools/web_scripted_drag.html).  Skips without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-scripted-drag: skipped (no Chrome) =="; exit 0; }
work=$(mktemp -d)
echo "== web-scripted-drag: building test_web_scripted_drag for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_scripted_drag" "$here/test_web_scripted_drag.xc" -q
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_scripted_drag.html" "$work/"
port=8987
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_scripted_drag.html?v=$$" >/dev/null 2>&1 &
CHR=$!
trap 'kill $SRV $CHR 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
echo "== web-scripted-drag: headless Chrome =="
for i in $(seq 1 45); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-scripted-drag: FAILED =="; exit 1; }
echo "== web-scripted-drag: OK =="
