#!/bin/sh
# run_durationfield.sh — UXDurationField (test_durationfield_views.xc): the count field and the unit popup,
# the names following the count, units and ranges, typing and choosing, what the value means, and a
# duration field in a JSON form.  On macOS with the AppKit driver in capture mode (no window shown),
# through ux_mac_run, and on win64 under Wine when wine is present.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_durationfield_views.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_durationfield_views" -q
  out=$(ux_mac_run -t 60 "$work/test_durationfield_views" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== durationfield (AppKit): OK ==" || { echo "== durationfield (AppKit): FAILED =="; fail=1; }
else
  echo "== durationfield (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_durationfield_views.exe" "$here/test_durationfield_views.xc" -q
  out=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 60 wine test_durationfield_views.exe 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== durationfield (Win32, Wine): OK ==" || { echo "== durationfield (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== durationfield (Win32): skipped (wine absent) =="
fi
exit $fail
