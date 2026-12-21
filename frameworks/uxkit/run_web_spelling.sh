#!/bin/sh
# run_web_spelling.sh -- the web-spelling gate (#1523): Foundation Bundle fetches and caches a word
# list (IndexedDB in the browser), the wasm worker checks text against it, and the editor shows the
# misspelled range with a CSS highlight.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh"; CHR=
xcc=${XCC_WORKER:-${XCC:-/opt/xcc/1.1/bin/xcc}}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-spelling: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-spelling: skipped (no compiler) =="; exit 0; }
work=$(mktemp -d)
echo "== web-spelling: building test_web_spelling for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_spelling" "$here/test_web_spelling.xc" -q
grep -q xccPost "$work/test_web_spelling.js" || { echo "== web-spelling: skipped (no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_spelling.html" "$work/"
printf 'the\nquick\nbrown\nfox\njumps\nover\nthe\nlazy\ndog\n' > "$work/dict.txt"
port=$(ux_free_port 8977)
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; ux_kill_tree $CHR; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-spelling: headless Chrome =="
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_spelling.html?v=$$" >/dev/null 2>&1 & CHR="$CHR $!"
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PAGE-FAIL" && { echo "== web-spelling: FAILED =="; exit 1; }
echo "$out" | grep -q "^PASS" || { echo "== web-spelling: FAILED =="; exit 1; }
echo "== web-spelling: OK =="
