#!/bin/sh
# run_model_view.sh — UXModelView in a window (test_model_view.xc): on AppKit (capture mode, run
# where the other AppKit gates run: ux_mac_run), win64 under Wine (no GL 3 there: the software
# renderer), and the web in headless Chrome (WebGL2).  Where there is GL, GL's frame must match the
# software picture within a tolerance.  Each leg skips when its platform is absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/procs.sh"; CHR=
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fails=0
leg() { # name, output
  echo "$2" | grep -a '^  (\|^  FAIL\|^PASS\|^FAIL\|^SKIP' | sed "s/^/  [$1] /"
  if echo "$2" | grep -aq '^PASS'; then echo "== model-view-$1: OK =="
  elif echo "$2" | grep -aq '^SKIP'; then echo "== model-view-$1: skipped =="
  else echo "== model-view-$1: FAILED =="; fails=1; fi
}
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
     "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
  "$xcc" -A arm64 -I "$here" "$here/test_model_view.xc" -Xlinker "$work/libUXAppKit.dylib" \
     -framework Cocoa -framework OpenGL -o "$work/mv_appkit" -q
  leg appkit "$(ux_mac_run -t 60 "$work/mv_appkit" 2>&1)"
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" "$here/test_model_view.xc" -o "$work/mv.exe" -q
  leg win64 "$(WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" timeout 60 wine "$work/mv.exe" 2>/dev/null | tr -d '\r')"
fi
# the web: the page runs the worker build and posts what it printed
wxcc=${XCC_WORKER:-"$here/../../compiler/bin/osx/xcc-xc"}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
if [ -x "$CHROME" ] && [ -x "$wxcc" ]; then
  case "$wxcc" in "$here/../../compiler/"*) export XCC_HOME=${XCC_HOME:-"$(cd "$here/../../compiler" && pwd)"} ;; esac
  mkdir "$work/web"
  "$wxcc" -A wasm32 -I "$here" -o "$work/web/test_model_view" "$here/test_model_view.xc" -q
  cp "$here/ux_web_browser.js" "$here/ux_web_page.js" "$here/tools/web_model_view.html" "$work/web/"
  port=8973
  ( cd "$work/web" && exec python3 "$here/tools/coi_server.py" $port ) >/dev/null 2>&1 & SRV=$!
  sleep 1
  "$CHROME" --headless=new --user-data-dir="$work/chrome" "http://localhost:$port/web_model_view.html?v=$$" >/dev/null 2>&1 & CHR="$CHR $!"
  for i in $(seq 1 40); do [ -f "$work/web/result.txt" ] && break; sleep 1; done
  leg web "$(cat "$work/web/result.txt" 2>/dev/null || echo 'FAIL: no result from the page')"
  kill $SRV 2>/dev/null; ux_kill_tree $CHR; sleep 1
else
  echo "== model-view-web: skipped (no Chrome, or no worker compiler at $wxcc) =="
fi
exit $fails
