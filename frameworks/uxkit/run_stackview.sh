#!/bin/sh
# run_stackview.sh — UXStack, the live stack container (test_stackview_views.xc): arranged views,
# re-layout on resize, add, remove, hide and show, nesting, wrapping, and a stack in an rsc document.
# On macOS with the AppKit driver in capture mode (no window shown), run where the other AppKit gates
# run (ux_mac_run: here, or on UX_MAC_GUI_HOST), and on win64 under Wine when wine is present.  The arithmetic alone is test_stackview, in run_overnight_tests.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_stackview_views.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_stackview_views" -q
  out=$(ux_mac_run -t 60 "$work/test_stackview_views" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== stackview (AppKit): OK ==" || { echo "== stackview (AppKit): FAILED =="; fail=1; }
else
  echo "== stackview (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_stackview_views.exe" "$here/test_stackview_views.xc" -q
  out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_stackview_views.exe 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== stackview (Win32, Wine): OK ==" || { echo "== stackview (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== stackview (Win32): skipped (wine absent) =="
fi
exit $fail
