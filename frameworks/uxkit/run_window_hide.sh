#!/bin/sh
# run_window_hide.sh -- a window that hides when its user closes it (test_window_hide.xc): setHidesOnClose,
# onShouldClose, hide() and show(), with the close box pressed as the app hears it and through the
# backend's own close.  On macOS with the AppKit driver in capture mode, run where the other AppKit gates
# run (ux_mac_run: here, or on UX_MAC_GUI_HOST); on win64 under Wine.  GTK: run_gtk_linux.sh test_window_hide.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ] && [ "${UXWH_SKIP_APPKIT:-0}" != 1 ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_window_hide.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_window_hide" -q
  out=$(ux_mac_run -t 60 "$work/test_window_hide" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== window-hide (AppKit): OK ==" || { echo "== window-hide (AppKit): FAILED =="; fail=1; }
else
  echo "== window-hide (AppKit): skipped =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_window_hide.exe" "$here/test_window_hide.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_window_hide.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== window-hide (Win32, Wine): OK ==" || { echo "== window-hide (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== window-hide (Win32): skipped (no wine) =="
fi
exit $fail
