#!/bin/sh
# run_web_print.sh -- the `web-print` gate: UXPrint in a REAL browser's worker run loop (headless
# Chrome, cross-origin isolated): the page goes into a sandboxed frame of its own and is printed from
# there; tools/web_print.html checks the frame and records its print().  A canary server on port 8974,
# which the page names in a style sheet and an image, must see no request.  Needs a compiler whose
# wasm32 loader has xccRequest (XCC_WORKER); skips cleanly without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-print: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-print: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-print: building test_web_print for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_print" "$here/test_web_print.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_print.js" || { echo "== web-print: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_print.html" "$work/"
port=8977
canary=8974
pkill -f "coi_server.py $port" 2>/dev/null || true
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
mkdir "$work/canary"
( cd "$work/canary" && exec python3 -I -m http.server $canary --bind 127.0.0.1 ) >"$work/canary.log" 2>&1 &
CAN=$!
CLK=
trap 'kill $SRV $CAN $CLK 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-print: headless Chrome =="
devtools=9336
( "$CHROME" --headless=new --remote-debugging-port=$devtools --user-data-dir="$work/chrome" "http://localhost:$port/web_print.html?v=$$" >/dev/null 2>&1 & )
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
[ $fail = 0 ] || { sed "s/^/  click: /" "$work/click.log" 2>/dev/null; echo "== web-print: FAILED =="; exit 1; }
echo "== web-print: OK =="
