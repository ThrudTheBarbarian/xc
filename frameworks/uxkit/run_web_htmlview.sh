#!/bin/sh
# run_web_htmlview.sh -- the `web-htmlview` gate: UXHTMLView in a REAL browser's worker run loop
# (headless Chrome, cross-origin isolated).  Its frame is a sandboxed <iframe>; tools/web_htmlview.html
# checks it, and run_web_htmlview_click.mjs clicks its links for real (DevTools protocol).  A canary server on port 8972, which the page names in an image, a
# style sheet, a frame, a <base>, a form and a refresh, must see no request.  Needs a compiler whose
# wasm32 loader has xccRequest (XCC_WORKER, default the in-tree bin/osx/xcc-xc); skips cleanly
# without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-htmlview: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-htmlview: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-htmlview: building test_web_htmlview for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_htmlview" "$here/test_web_htmlview.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_htmlview.js" || { echo "== web-htmlview: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_htmlview.html" "$work/"
port=8973
canary=8972
pkill -f "coi_server.py $port" 2>/dev/null || true
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
mkdir "$work/canary"
( cd "$work/canary" && exec python3 -I -m http.server $canary --bind 127.0.0.1 ) >"$work/canary.log" 2>&1 &
CAN=$!
CLK=
trap 'kill $SRV $CAN $CLK 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-htmlview: headless Chrome =="
devtools=9334
( "$CHROME" --headless=new --remote-debugging-port=$devtools --user-data-dir="$work/chrome" "http://localhost:$port/web_htmlview.html?v=$$" >/dev/null 2>&1 & )
node "$here/run_web_htmlview_click.mjs" $devtools >"$work/click.log" 2>&1 &
CLK=$!
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
fail=0
echo "$out" | grep -q "^PAGE-FAIL" && fail=1
echo "$out" | grep -q "^PASS" || fail=1
if grep -q 'GET\|POST\|HEAD' "$work/canary.log"; then
    echo "  FAIL the page reached the network:"; sed 's/^/    /' "$work/canary.log"; fail=1
else
    echo "  ok   nothing reached the network"
fi
[ $fail = 0 ] || { sed "s/^/  click: /" "$work/click.log" 2>/dev/null; echo "== web-htmlview: FAILED =="; exit 1; }
echo "== web-htmlview: OK =="
