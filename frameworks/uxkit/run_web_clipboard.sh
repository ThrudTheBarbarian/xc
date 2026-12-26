#!/bin/sh
# run_web_clipboard.sh -- UXPasteboard.general() on the web in a real browser's worker run loop (headless
# Chrome, cross-origin isolated): a styled copy reaches the page as one copy of its text, HTML and picture
# (test_web_clipboard.xc).  Needs a compiler whose wasm32 loader has xccRequest (XCC_WORKER, default the
# in-tree bin/osx/xcc-xc); skips cleanly without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh"; CHR=
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-clipboard: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-clipboard: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-clipboard: building test_web_clipboard for wasm32 =="
if ! "$xcc" -A wasm32 -I "$here" -o "$work/test_web_clipboard" "$here/test_web_clipboard.xc" -q; then
  echo "== web-clipboard: FAILED (build) =="; rm -rf "$work"; exit 1
fi
grep -q xccPost "$work/test_web_clipboard.js" || { echo "== web-clipboard: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_clipboard.html" "$work/"
port=8974
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; ux_kill_tree $CHR; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-clipboard: headless Chrome =="
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_clipboard.html?v=$$" >/dev/null 2>&1 & CHR="$CHR $!"
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-clipboard: FAILED =="; exit 1; }
echo "== web-clipboard: OK =="
