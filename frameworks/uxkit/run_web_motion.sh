#!/bin/sh
# run_web_motion.sh -- UXAccessibility.prefersReducedMotion in headless Chrome's worker run loop: run
# once with --force-prefers-reduced-motion (the app must say reduced) and once without (motion
# allowed), the page checking the app's answer against its own media query.  Needs the worker hooks
# (XCC_WORKER, default the in-tree compiler); skips cleanly without one or Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-motion: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-motion: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-motion: building test_web_motion for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_motion" "$here/test_web_motion.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_motion.js" || { echo "== web-motion: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_motion.html" "$work/"
port=8967
pkill -f "coi_server.py $port" 2>/dev/null || true
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
fail=0
for expect in 1 0; do
    rm -f "$work/result.txt"
    if [ $expect = 1 ]; then flag=--force-prefers-reduced-motion; else flag=--no-first-run; fi
    echo "== web-motion: headless Chrome ($flag) =="
    ( "$CHROME" --headless=new $flag --user-data-dir="$work/chrome$expect" "http://localhost:$port/web_motion.html?expect=$expect&v=$$" >/dev/null 2>&1 & )
    for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
    out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
    echo "$out"
    pkill -f "user-data-dir=$work/chrome$expect" 2>/dev/null || true
    echo "$out" | grep -q "^PAGE-FAIL" && fail=1
    echo "$out" | grep -q "^PASS" || fail=1
done
[ $fail = 0 ] || { echo "== web-motion: FAILED =="; exit 1; }
echo "== web-motion: OK =="
