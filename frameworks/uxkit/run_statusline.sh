#!/bin/sh
# run_statusline.sh — UXStatusLine (test_statusline_views.xc): the message, bar and Cancel laid out across
# the line, the bar's states, Cancel, progress posted from another thread, and a status line in a
# JSON form.  On macOS with the AppKit driver in capture mode (no window shown), run where the other
# AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST), and on win64 under Wine when wine is present.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_statusline_views.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_statusline_views" -q
  out=$(ux_mac_run -t 60 "$work/test_statusline_views" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== statusline (AppKit): OK ==" || { echo "== statusline (AppKit): FAILED =="; fail=1; }
else
  echo "== statusline (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_statusline_views.exe" "$here/test_statusline_views.xc" -q
  out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_statusline_views.exe 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== statusline (Win32, Wine): OK ==" || { echo "== statusline (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== statusline (Win32): skipped (wine absent) =="
fi
exit $fail
