#!/bin/sh
# run_background.sh -- an app that keeps working with no window open (test_background.xc): its status
# item (a menu-bar extra on macOS, a tray icon on Windows), opening at login, and, on Windows, the run
# loop going on after the last window closes until a click on the status item brings a window back.
# On macOS with the AppKit driver in capture mode, run where the other AppKit gates run (ux_mac_run:
# here, or on UX_MAC_GUI_HOST); a status item shows in that Mac's menu bar while it runs.  On win64
# under Wine twice, the second time started with --login.  GTK: run_gtk_linux.sh test_background.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_background.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_background" -q
  out=$(ux_mac_run -t 60 "$work/test_background" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== background (AppKit): OK ==" || { echo "== background (AppKit): FAILED =="; fail=1; }
else
  echo "== background (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_background.exe" "$here/test_background.xc" -q
  for login in 0 1; do
    if [ $login = 1 ]; then arg=--login; else arg=; fi
    out=$(UXBG_LOGIN=$login WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_background.exe" $arg 2>/dev/null) || true
    printf '%s\n' "$out"
    printf '%s\n' "$out" | grep -q '^PASS' && echo "== background (Win32, Wine, login=$login): OK ==" || { echo "== background (Win32, Wine, login=$login): FAILED =="; fail=1; }
  done
else
  echo "== background (Win32): skipped (no wine) =="
fi
exit $fail
