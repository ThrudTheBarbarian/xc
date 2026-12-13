#!/bin/sh
# run_web_toolbar_live.sh -- an inline UXToolbar and a UXFormatBar in headless Chrome, driven by real mousedown and
# mouseup events on the canvas (test_web_toolbar_live.xc, tools/web_toolbar_live.html): each click fires once, the
# release reaching the bar through trackMouse as a person's does.  Skips without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-toolbar-live: skipped (no Chrome) =="; exit 0; }
work=$(mktemp -d)
echo "== web-toolbar-live: building test_web_toolbar_live for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_toolbar_live" "$here/test_web_toolbar_live.xc" -q
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_toolbar_live.html" "$work/"
port=8983
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_toolbar_live.html?v=$$" >/dev/null 2>&1 &
CHR=$!
trap 'kill $SRV $CHR 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
echo "== web-toolbar-live: headless Chrome =="
for i in $(seq 1 45); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-toolbar-live: FAILED =="; exit 1; }
echo "== web-toolbar-live: OK =="
