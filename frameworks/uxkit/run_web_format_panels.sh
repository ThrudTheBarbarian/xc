#!/bin/sh
# run_web_format_panels.sh -- the Format menu's Show Fonts and Show Colours (UXFormatPanels) in headless
# Chrome's worker run loop: UXKit's own modeless panels, drawn on the page's canvas, follow the
# selection across two text views and apply their controls' changes live (format_panels_body.xc).
# Needs the worker hooks (XCC_WORKER, default the in-tree compiler); skips cleanly without one or Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-format-panels: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-format-panels: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-format-panels: building test_web_format_panels for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_format_panels" "$here/test_web_format_panels.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_format_panels.js" || { echo "== web-format-panels: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_format_panels.html" "$work/"
port=8941
pkill -f "coi_server.py $port" 2>/dev/null || true
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-format-panels: headless Chrome =="
( "$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_format_panels.html?v=$$" >/dev/null 2>&1 & )
for i in $(seq 1 45); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PAGE-FAIL" && { echo "== web-format-panels: FAILED =="; exit 1; }
echo "$out" | grep -q "^PASS" || { echo "== web-format-panels: FAILED =="; exit 1; }
echo "== web-format-panels: OK =="
