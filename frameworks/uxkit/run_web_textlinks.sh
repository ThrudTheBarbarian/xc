#!/bin/sh
# run_web_textlinks.sh -- links in a read-only text view's editor on the page, in headless Chrome: a
# click on one reaches the delegate, a click on plain text or a drag does not (textlinks_body.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh"; CHR=
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
# The in-tree compilers find their OWN support tree (loader, libraries) only through XCC_HOME until
# compiler 593: run from here they would otherwise fall back to the installed one.
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-textlinks: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-textlinks: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-textlinks: building test_web_textlinks for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_textlinks" "$here/test_web_textlinks.xc" -q
grep -q xccPost "$work/test_web_textlinks.js" || { echo "== web-textlinks: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_textlinks.html" "$work/"
port=8973
port=$(ux_free_port $port)
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; ux_kill_tree $CHR; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-textlinks: headless Chrome =="
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_textlinks.html?v=$$" >/dev/null 2>&1 & CHR="$CHR $!"
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-textlinks: FAILED =="; exit 1; }
echo "== web-textlinks: OK =="
