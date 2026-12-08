#!/bin/sh
# run_web_notify.sh -- the `web-notify` gate: UXNotifier in a REAL browser's worker run loop (headless
# Chrome, cross-origin isolated).  The profile allows the page to notify (as a user's Allow would);
# tools/web_notify.html checks the Notification the app posts and plays the user's click on it.  Needs a compiler whose wasm32 loader
# has xccRequest (XCC_WORKER, default the in-tree bin/osx/xcc-xc); skips cleanly without one or
# without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
case "$xcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-notify: skipped (no Chrome) =="; exit 0; }
[ -x "$xcc" ] || { echo "== web-notify: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-notify: building test_web_notify for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_notify" "$here/test_web_notify.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_notify.js" || { echo "== web-notify: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_notify.html" "$work/"
port=8975
pkill -f "coi_server.py $port" 2>/dev/null || true
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null; sleep 1; rm -rf "$work" 2>/dev/null' EXIT
sleep 1
echo "== web-notify: headless Chrome =="
# the page's origin allowed to notify in the profile, as a user's Allow at the prompt leaves it (headless
# Chrome takes no permission granted through the DevTools protocol for notifications)
mkdir -p "$work/chrome/Default"
printf '{"profile":{"content_settings":{"exceptions":{"notifications":{"http://localhost:%s,*":{"setting":1}}}}}}' $port \
    > "$work/chrome/Default/Preferences"
( "$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_notify.html?v=$$" >/dev/null 2>&1 & )
for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
echo "$out"
fail=0
echo "$out" | grep -q "^PAGE-FAIL" && fail=1
echo "$out" | grep -q "^PASS" || fail=1
[ $fail = 0 ] || { echo "== web-notify: FAILED =="; exit 1; }
echo "== web-notify: OK =="
