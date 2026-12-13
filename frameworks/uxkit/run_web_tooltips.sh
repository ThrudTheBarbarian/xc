#!/bin/sh
# run_web_tooltips.sh -- the page's half of tooltips in headless Chrome (tools/web_tooltips.html): a
# window's tooltip regions handed to ux_web_page.js, and real pointer moves over the canvas setting its
# title to the words under the pointer.  The driver's half (the regions it hands over) is test_tooltips
# under node (run_tooltips.sh).
set -e
here=$(cd "$(dirname "$0")" && pwd)
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "== web-tooltips: skipped (no Chrome) =="; exit 0; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/ux_web_page.js" "$here/tools/web_tooltips.html" "$work/"
port=8949
( cd "$work" && exec python3 -m http.server $port ) >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null; rm -rf "$work"' EXIT
sleep 1
echo "== web-tooltips: headless Chrome =="
title=$("$CHROME" --headless=new --user-data-dir="$work/chrome" --virtual-time-budget=4000 --dump-dom "http://localhost:$port/web_tooltips.html?v=$$" 2>/dev/null \
        | sed -n 's:.*<title>\(.*\)</title>.*:\1:p')
echo "$title"
case "$title" in PASS*) ;; *) echo "== web-tooltips: FAILED =="; exit 1 ;; esac
echo "== web-tooltips: OK =="
