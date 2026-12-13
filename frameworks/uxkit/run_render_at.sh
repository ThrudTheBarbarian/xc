#!/bin/sh
# run_render_at.sh — UXView.renderAt (test_render_at.xc): a view drawn at a size into an image, independent
# of any window.  On macOS with the AppKit driver in capture mode, run where the other AppKit gates run
# (ux_mac_run), on win64 under Wine, wasm32 under node and in headless Chrome when they are present.  The same test
# elsewhere: sh run_gtk_linux.sh test_render_at, run_ios_render_at.sh, run_android_render_at.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_render_at.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_render_at" -q
  out=$(ux_mac_run -t 60 "$work/test_render_at" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== render-at (AppKit): OK ==" || { echo "== render-at (AppKit): FAILED =="; fail=1; }
else
  echo "== render-at (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_render_at.exe" "$here/test_render_at.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_render_at.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== render-at (Win32, Wine): OK ==" || { echo "== render-at (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== render-at (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_render_at" "$here/test_render_at.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_render_at.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== render-at (web, node): OK ==" || { echo "== render-at (web, node): FAILED =="; fail=1; }
else
  echo "== render-at (web): skipped (no node) =="
fi
# the browser's own canvas: the worker's OffscreenCanvas, in headless Chrome
if [ "$(uname)" = Darwin ]; then
  out=$(TEST=test_render_at sh "$here/run_web_textview_doc.sh" 2>&1) || true
  printf '%s\n' "$out" | grep -E "^  |^PASS|^FAIL|^PAGE|^=="
  printf '%s\n' "$out" | grep -q "^== test_render_at: OK ==" && echo "== render-at (web, Chrome): OK ==" || { echo "== render-at (web, Chrome): FAILED =="; fail=1; }
fi
exit $fail
