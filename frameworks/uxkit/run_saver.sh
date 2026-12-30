#!/bin/sh
# run_saver.sh — the macOS .saver bridge (test_saver_bridge.xc, UXSaverView.m, test_saver_view.m):
# a headless app serves its content view to a .saver bundle's ScreenSaverView over loopback, and a
# harness renders that view into bitmaps and checks what it shows (run where the other AppKit gates
# run, ux_mac_run: here or on UX_MAC_GUI_HOST).  No window is shown and the system's screen saver
# is never started; installing the bundle in ~/Library/Screen Savers is a person's check.  Skips
# cleanly where not macOS.
set -e
here=$(cd "$(dirname "$0")" && pwd)
if [ "$(uname -s)" != Darwin ]; then
  echo "== saver view (macOS): skipped (not macOS) =="
  exit 0
fi
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
  "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_saver_bridge.xc" \
  -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_saver_bridge" -q
sh "$here/tools/build_saver.sh" "$work/UXTest.saver" uxtest "UXKit Test"
cc -fobjc-arc -fno-objc-msgsend-selector-stubs "$here/test_saver_view.m" \
  -framework Cocoa -framework ScreenSaver -o "$work/test_saver_view"
out=$(ux_mac_run -t 90 \
  UX_SAVER_APP="$work/test_saver_bridge" UX_SAVER_BUNDLE="$work/UXTest.saver" UX_SAVER_IDENT=uxtest \
  "$work/test_saver_view" 2>&1) || true
printf '%s\n' "$out"
if printf '%s\n' "$out" | grep -q '^PASS:.*(saver view)' && ! printf '%s\n' "$out" | grep -qE '^  FAIL|^FAIL'; then
  echo "== saver view (macOS): OK =="
  exit 0
fi
echo "== saver view (macOS): FAILED =="
exit 1
