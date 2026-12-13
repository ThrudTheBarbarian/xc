#!/bin/sh
# run_tooltips.sh — tooltips (test_tooltips.xc): UXView.setToolTip's regions, and each backend's own
# tooltips read back from the platform.  On macOS with the AppKit driver in capture mode (no window
# shown), run where the other AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST); on win64
# under Wine and wasm32 under node when they are present.  The same test on GTK:
# sh run_gtk_linux.sh test_tooltips; the page's half in Chrome: run_web_tooltips.sh; Android:
# run_android_tooltips.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_tooltips.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_tooltips" -q
  out=$(ux_mac_run -t 60 "$work/test_tooltips" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== tooltips (AppKit): OK ==" || { echo "== tooltips (AppKit): FAILED =="; fail=1; }
else
  echo "== tooltips (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_tooltips.exe" "$here/test_tooltips.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_tooltips.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== tooltips (Win32, Wine): OK ==" || { echo "== tooltips (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== tooltips (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_tooltips" "$here/test_tooltips.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_tooltips.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== tooltips (web, node): OK ==" || { echo "== tooltips (web, node): FAILED =="; fail=1; }
else
  echo "== tooltips (web): skipped (no node) =="
fi
exit $fail
