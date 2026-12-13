#!/bin/sh
# run_toolbar_inline.sh — an inline UXToolbar beside a UXFormatBar (test_toolbar_inline.xc): a view UXKit
# draws, lit under the pointer and out again as it moves on, acting on the release, and drawn in the
# format bar's band, faces, hairline and ink.  On macOS with the AppKit driver in capture mode (no window
# shown), run where the other AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST), and on win64
# under Wine and wasm32 under node when they are present.  The same test on GTK:
# sh run_gtk_linux.sh test_toolbar_inline.  UX_SHOT=<dir> keeps the pictures.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_toolbar_inline.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_toolbar_inline" -q
  out=$(ux_mac_run -t 60 "$work/test_toolbar_inline" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== toolbar-inline (AppKit): OK ==" || { echo "== toolbar-inline (AppKit): FAILED =="; fail=1; }
else
  echo "== toolbar-inline (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_toolbar_inline.exe" "$here/test_toolbar_inline.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_toolbar_inline.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== toolbar-inline (Win32, Wine): OK ==" || { echo "== toolbar-inline (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== toolbar-inline (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_toolbar_inline" "$here/test_toolbar_inline.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_toolbar_inline.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== toolbar-inline (web, node): OK ==" || { echo "== toolbar-inline (web, node): FAILED =="; fail=1; }
else
  echo "== toolbar-inline (web): skipped (no node) =="
fi
exit $fail
