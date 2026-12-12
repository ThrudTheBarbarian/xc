#!/bin/sh
# run_search_field.sh — UXSearchField (test_search_field.xc): typed text offered in each scope, tokens made
# with Down and Return or a typed "scope:", the query to a string and back, Backspace and Escape through the
# platform's own field, a delegate's offers and recent searches.  On macOS with the AppKit driver in capture
# mode (no window shown), run where the other AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST),
# and on win64 under Wine and wasm32 under node when they are present.  The same test elsewhere:
# sh run_gtk_linux.sh test_search_field, run_ios_search_field.sh, run_android_search_field.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_search_field.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_search_field" -q
  out=$(ux_mac_run -t 60 "$work/test_search_field" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== search-field (AppKit): OK ==" || { echo "== search-field (AppKit): FAILED =="; fail=1; }
else
  echo "== search-field (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_search_field.exe" "$here/test_search_field.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_search_field.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== search-field (Win32, Wine): OK ==" || { echo "== search-field (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== search-field (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_search_field" "$here/test_search_field.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_search_field.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== search-field (web, node): OK ==" || { echo "== search-field (web, node): FAILED =="; fail=1; }
else
  echo "== search-field (web): skipped (no node) =="
fi
exit $fail
