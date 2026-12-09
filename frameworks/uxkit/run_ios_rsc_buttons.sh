#!/bin/sh
# run_ios_rsc_buttons.sh — the `ios-rsc-buttons` gate: a JSON form's buttons on the simulator take UIKit's
# width for their titles (none wraps).  Skips cleanly when the simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-rsc-buttons: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-rsc-buttons: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"; ux_sim_cleanup' EXIT
echo "== ios-rsc-buttons: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
# One in-house link: the ObjC shell object merges in, the frameworks and
# libobjc bind through the SDK's .tbd stubs. No clang link, no stopgap —
# compiler bugs 138/140 (uxkit 027/028/029) closed 2026-09-04.
XCC_HOME="$here/../../compiler" "$xcc" -A ios-sim -I "$here" "$here/test_ios_rsc_buttons.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosRscButtons" -q

echo "== ios-rsc-buttons: bundling + launching =="
APP="$work/UXIosRscButtons.app"; mkdir "$APP"
cp "$work/UXIosRscButtons" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-rsc-buttons</string>
  <key>CFBundleExecutable</key><string>UXIosRscButtons</string>
  <key>CFBundleName</key><string>UXIosRscButtons</string>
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
[ "${UX_SIM_WINDOW:-}" = 1 ] && open -a Simulator --args -CurrentDeviceUDID "$UDID" && sleep 3
xcrun simctl install "$UDID" "$APP"
out=$(timeout 60 xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-rsc-buttons 2>&1 | tee /dev/stderr) || true
echo "$out" | grep -q "^PASS" || { echo "== ios-rsc-buttons: FAILED =="; exit 1; }
echo "== ios-rsc-buttons: OK =="
