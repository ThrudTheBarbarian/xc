#!/bin/sh
# run_web_toolbar_sheet.sh -- UXToolbar's drawn customisation sheet in headless Chrome
# (test_toolbar_sheet.xc): drags in, along and off the bar, each saved, and Reset to Defaults.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-toolbar-sheet: skipped (no Chrome) =="; exit 0; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "== web-toolbar-sheet: building test_toolbar_sheet for wasm32 =="
"$xcc" -A wasm32 -I "$here" -o "$work/test_toolbar_sheet" "$here/test_toolbar_sheet.xc" -q
cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_toolbar_sheet.html" "$work/"
port=8947
( cd "$work" && exec python3 -m http.server $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; rm -rf "$work"' EXIT
sleep 1
echo "== web-toolbar-sheet: headless Chrome =="
title=$("$CHROME" --headless=new --user-data-dir="$work/chrome" --virtual-time-budget=8000 --dump-dom "http://localhost:$port/web_toolbar_sheet.html?v=$$" 2>/dev/null \
        | sed -n 's:.*<title>\(.*\)</title>.*:\1:p')
echo "$title"
case "$title" in PASS*) ;; *) echo "== web-toolbar-sheet: FAILED =="; exit 1 ;; esac
echo "== web-toolbar-sheet: OK =="
