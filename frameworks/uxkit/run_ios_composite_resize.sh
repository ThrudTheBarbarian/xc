#!/bin/sh
# run_ios_composite_resize.sh — the `ios-composite-resize` gate, in the simulator
# (test_ios_composite_resize.xc): a composite control lays its parts out again when its size changes.
# A phone form's search field stretched between margins of 8 by the theme must end 8 points short of
# the screen's edge: its border layer, its native typing field, UXKit's snapshot, and a real screenshot
# (checked here).  Skips cleanly when the simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-composite-resize: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-composite-resize: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d)
trap '[ -n "$UDID" ] && xcrun simctl uninstall "$UDID" com.compile-xc.ios-composite-resize 2>/dev/null; rm -rf "$work"; ux_sim_cleanup' EXIT
UDID=
echo "== ios-composite-resize: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
XCC_HOME="$here/../../compiler" "$xcc" -A ios-sim -I "$here" "$here/test_ios_composite_resize.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosCompositeResize" -q

echo "== ios-composite-resize: bundling + launching =="
APP="$work/UXIosCompositeResize.app"; mkdir "$APP"
cp "$work/UXIosCompositeResize" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-composite-resize</string>
  <key>CFBundleExecutable</key><string>UXIosCompositeResize</string>
  <key>CFBundleName</key><string>UXIosCompositeResize</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>UILaunchScreen</key><dict/>
</dict>
</plist>
PLIST

UDID=$(xcrun simctl list devices available | grep -m1 "iPhone 16 Pro (" | grep -oE "[0-9A-F-]{36}")
[ -n "$UDID" ] || UDID=$(xcrun simctl list devices available | grep -m1 "iPhone" | grep -oE "[0-9A-F-]{36}")
ux_sim_boot "$UDID"
xcrun simctl install "$UDID" "$APP"
rm -f "$work/out.log" "$work/screen.png"
xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-composite-resize >"$work/out.log" 2>&1 &
app=$!
i=0
while [ $i -lt 300 ] && ! grep -q "^READY" "$work/out.log"; do sleep 0.1; i=$((i + 1)); done
if grep -q "^READY" "$work/out.log"; then
    xcrun simctl io "$UDID" screenshot "$work/screen.png" >/dev/null 2>&1 || true
fi
wait $app || true
cat "$work/out.log"
fail=0
grep -q "^PASS" "$work/out.log" || fail=1
# the real screenshot: the search field's border, on its middle row, ends 8 points short of the edge
set -- $(grep "^READY" "$work/out.log" | head -1 | tr -d '\r')
if [ -s "$work/screen.png" ] && [ "${3:-0}" -gt 0 ] 2>/dev/null; then
    shot=$(python3 "$here/tools/png_row_ink.py" "$work/screen.png" "$2" "$3" "$4") || shot="error"
    echo "  screenshot: $shot"
    case "$shot" in ok*) ;; *) fail=1 ;; esac
else
    echo "  screenshot: none (READY $*)"; fail=1
fi
[ -z "${UX_IOS_SHOT:-}" ] || cp "$work/screen.png" "$UX_IOS_SHOT.png" 2>/dev/null || true
[ $fail = 0 ] || { echo "== ios-composite-resize: FAILED =="; exit 1; }
echo "== ios-composite-resize: OK =="
