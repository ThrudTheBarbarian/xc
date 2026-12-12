#!/bin/sh
# run_field_selection.sh — a text field's caret and selection (test_field_selection.xc): setSelection and
# selectionStart/Length read back, replaceSelection typed over a span with onChange once, positions in
# code points ("é" and an emoji), the user's caret move, Tab and Return offered to the owner first.  On
# macOS with the AppKit driver in capture mode (no window shown), run where the other AppKit gates run
# (ux_mac_run: here, or on UX_MAC_GUI_HOST), and on win64 under Wine and wasm32 under node when they are
# present.  The same test elsewhere: sh run_gtk_linux.sh test_field_selection, run_ios_field_selection.sh,
# run_android_field_selection.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_field_selection.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_field_selection" -q
  out=$(ux_mac_run -t 60 "$work/test_field_selection" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== field-selection (AppKit): OK ==" || { echo "== field-selection (AppKit): FAILED =="; fail=1; }
else
  echo "== field-selection (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_field_selection.exe" "$here/test_field_selection.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_field_selection.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== field-selection (Win32, Wine): OK ==" || { echo "== field-selection (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== field-selection (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_field_selection" "$here/test_field_selection.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_field_selection.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== field-selection (web, node): OK ==" || { echo "== field-selection (web, node): FAILED =="; fail=1; }
else
  echo "== field-selection (web): skipped (no node) =="
fi
exit $fail
