#!/bin/sh
# run_web_textview_doc.sh -- a text view laid out in a document, in headless Chrome: its content height
# follows its text and width, and read-only it refuses the user's typing but selects
# (test_web_textview_doc.xc, tools/web_textview_doc.html).  TEST=<name> runs another page test the same
# way (its page tools/<name minus test_>.html).  The server and Chrome are stopped by their own PIDs.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-${XCC:-"$here/../../compiler/bin/osx/xcc-xc"}}
test=${TEST:-test_web_textview_doc}
page=$(echo "$test" | sed 's/^test_//').html
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== $test: skipped (no Chrome) =="; exit 0; }
work=$(mktemp -d /tmp/uxwebtv.XXXXXX)
"$xcc" -A wasm32 -I "$here" -o "$work/$test" "$here/$test.xc" -q 2>/dev/null
grep -q xccPost "$work/$test.js" || { echo "== $test: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/$page" "$work/"
port=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/$page?v=$$" >/dev/null 2>&1 &
CHR=$!
trap 'kill $SRV $CHR 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PAGE-FAIL" && { echo "== $test: FAILED =="; exit 1; }
echo "$out" | grep -q "^PASS" || { echo "== $test: FAILED =="; exit 1; }
echo "== $test: OK =="
