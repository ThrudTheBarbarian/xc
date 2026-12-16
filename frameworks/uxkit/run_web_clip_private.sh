#!/bin/sh
# run_web_clip_private.sh -- a private board in the clipboard's place (UXPasteboard.setGeneral) in a real
# browser's worker run loop (headless Chrome, cross-origin isolated): the page's <input> over a field and
# the text view's editor cut, copy and paste through it (test_web_clip_private.xc).  Needs a compiler
# whose wasm32 loader has xccRequest (XCC_WORKER, default the in-tree bin/osx/xcc-xc); skips cleanly
# without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh"; CHR=
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-clip-private: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-clip-private: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-clip-private: building test_web_clip_private for wasm32 =="
if ! "$xcc" -A wasm32 -I "$here" -o "$work/test_web_clip_private" "$here/test_web_clip_private.xc" -q; then
  echo "== web-clip-private: FAILED (build) =="; rm -rf "$work"; exit 1
fi
grep -q xccPost "$work/test_web_clip_private.js" || { echo "== web-clip-private: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_clip_private.html" "$work/"
port=8973
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; ux_kill_tree $CHR; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-clip-private: headless Chrome =="
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_clip_private.html?v=$$" >/dev/null 2>&1 & CHR="$CHR $!"
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-clip-private: FAILED =="; exit 1; }
echo "== web-clip-private: OK =="
