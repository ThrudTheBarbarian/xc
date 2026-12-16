#!/bin/sh
# run_window_slots.sh -- window handles are reused (test_window_slots.xc): 200 windows opened and closed,
# then one more, valid, drawn and with nothing of the windows that had its handle before.  On macOS with
# the AppKit driver in capture mode, run where the other AppKit gates run (ux_mac_run: here, or on
# UX_MAC_GUI_HOST); on win64 under Wine; on the web under node and the recording rig.  GTK:
# run_gtk_linux.sh test_window_slots; iOS: run_ios_window_slots.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ] && [ "${UXWS_SKIP_APPKIT:-0}" != 1 ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_window_slots.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_window_slots" -q
  out=$(ux_mac_run -t 60 "$work/test_window_slots" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== window-slots (AppKit): OK ==" || { echo "== window-slots (AppKit): FAILED =="; fail=1; }
else
  echo "== window-slots (AppKit): skipped =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_window_slots.exe" "$here/test_window_slots.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_window_slots.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== window-slots (Win32, Wine): OK ==" || { echo "== window-slots (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== window-slots (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_window_slots" "$here/test_window_slots.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_window_slots.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== window-slots (web): OK ==" || { echo "== window-slots (web): FAILED =="; fail=1; }
else
  echo "== window-slots (web): skipped (no node) =="
fi
exit $fail
