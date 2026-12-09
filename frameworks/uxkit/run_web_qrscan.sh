#!/bin/sh
# run_web_qrscan.sh -- the `web-qrscan` gate: UXQRScanner (UXCamera on getUserMedia, UXQRDecoder on each
# frame) in a REAL browser's worker run loop: headless Chrome with a fake camera playing a clip of a QR
# code that holds 64 binary bytes (tools/qr/qr_y4m.xc), the camera allowed as a user's Allow would.  The
# app must get the 64 bytes back.  Then once more with the camera refused: the app hears it.  Needs a
# compiler whose wasm32 loader has xccRequest (XCC_WORKER); skips cleanly without one or without Chrome.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC_WORKER:-${XCC:-xcc}}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-qrscan: skipped (no Chrome) =="; exit 0; }
command -v "$xcc" >/dev/null 2>&1 || { echo "== web-qrscan: skipped (no compiler at $xcc) =="; exit 0; }
work=$(mktemp -d)
echo "== web-qrscan: building test_web_qrscan for wasm32, and the camera's clip =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_web_qrscan" "$here/test_web_qrscan.xc" -q 2>/dev/null
grep -q xccPost "$work/test_web_qrscan.js" || { echo "== web-qrscan: skipped (this compiler's loader has no xccPost) =="; rm -rf "$work"; exit 0; }
"$xcc" -I "$here" -o "$work/qr_y4m" "$here/tools/qr/qr_y4m.xc" -q
UX_QR_Y4M="$work/qr.y4m" "$work/qr_y4m" >/dev/null
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_qrscan.html" "$work/"
port=8977
( cd "$work" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 &
SRV=$!
# (cleanup can find nothing left to stop; the gate's verdict is the OK or FAILED line, not its status)
cleanup() { kill $SRV 2>/dev/null; pkill -f "user-data-dir=$work/chrome" 2>/dev/null || true; sleep 1; rm -rf "$work" 2>/dev/null || true; }
trap cleanup EXIT
sleep 1
fail=0
for mode in allowed denied; do
    echo "== web-qrscan: headless Chrome, the camera $mode =="
    rm -rf "$work/chrome" "$work/result.txt"
    if [ $mode = allowed ]; then ui=--use-fake-ui-for-media-stream; q=; else ui=--use-fake-ui-for-media-stream=deny; q='&denied=1'; fi
    ( "$CHROME" --headless=new --user-data-dir="$work/chrome" $ui --use-fake-device-for-media-stream \
        --use-file-for-fake-video-capture="$work/qr.y4m" "http://localhost:$port/web_qrscan.html?v=$$$q" >/dev/null 2>&1 & )
    for i in $(seq 1 40); do [ -f "$work/result.txt" ] && break; sleep 1; done
    pkill -f "user-data-dir=$work/chrome" 2>/dev/null || true
    out=$(cat "$work/result.txt" 2>/dev/null || echo "FAIL: no result from the page")
    echo "$out"
    echo "$out" | grep -q "^PAGE-FAIL" && fail=1
    echo "$out" | grep -q "^PASS" || fail=1
    sleep 1
done
[ $fail = 0 ] || { echo "== web-qrscan: FAILED =="; exit 1; }
echo "== web-qrscan: OK =="
exit 0
