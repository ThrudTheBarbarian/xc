#!/bin/sh
# run_web_workspace.sh -- UXWorkspace.openFile on the web, in a real browser's worker run loop (headless
# Chrome, cross-origin isolated): a file the app wrote downloads under its own name and MIME type, and a
# missing file is false (test_web_workspace.xc, checked by tools/web_workspace.html).  Needs a compiler
# whose wasm32 loader has xccPost (XCC_WORKER, default the in-tree bin/osx/xcc-xc); skips cleanly
# without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh" # ux_free_port, ux_kill_tree: only what this runner started
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-workspace: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-workspace: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-workspace: building test_web_workspace for wasm32 =="
if ! "$xcc" -A wasm32 -I "$here" -o "$work/test_web_workspace" "$here/test_web_workspace.xc" -q; then
  echo "== web-workspace: FAILED (build) =="; rm -rf "$work"; exit 1
fi
grep -q xccPost "$work/test_web_workspace.js" || { echo "== web-workspace: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_workspace.html" "$work/"
port=$(ux_free_port 8975)
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
CHR=
# Chrome is stopped by its own process id, never by a pattern
trap 'kill $SRV 2>/dev/null; [ -n "$CHR" ] && ux_kill_tree $CHR; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-workspace: headless Chrome =="
"$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_workspace.html?v=$$" >/dev/null 2>&1 &
CHR=$!
for i in $(seq 1 60); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
echo "$out" | grep -q "^PASS" || { echo "== web-workspace: FAILED =="; exit 1; }
echo "== web-workspace: OK =="
