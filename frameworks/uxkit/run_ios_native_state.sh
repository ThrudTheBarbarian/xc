#!/bin/sh
# run_ios_native_state.sh — the `ios-native-state` gate, in the simulator (test_ios_native_state.xc): a
# native control's state reaches UIKit however the order falls.  Pop-ups filled before or after the
# window is shown, hidden at first or not; a field's placeholder set before or after; and a form from
# a resource file in a second window, its pop-up shown by the phone theme and filled after the load,
# a pop-up with its own items, its search field's placeholder from the file.  Skips cleanly when the
# simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-native-state: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-native-state: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d)
trap '[ -n "$UDID" ] && xcrun simctl uninstall "$UDID" com.compile-xc.ios-native-state 2>/dev/null; rm -rf "$work"; ux_sim_cleanup' EXIT
UDID=
echo "== ios-native-state: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
XCC_HOME="$here/../../compiler" "$xcc" -A ios-sim -I "$here" "$here/test_ios_native_state.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosNativeState" -q

echo "== ios-native-state: bundling + launching =="
APP="$work/UXIosNativeState.app"; mkdir "$APP"
cp "$work/UXIosNativeState" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-native-state</string>
  <key>CFBundleExecutable</key><string>UXIosNativeState</string>
  <key>CFBundleName</key><string>UXIosNativeState</string>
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
xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-native-state >"$work/out.log" 2>&1 &
app=$!
i=0
while [ $i -lt 300 ] && ! grep -q "^READY" "$work/out.log"; do sleep 0.1; i=$((i + 1)); done
if grep -q "^READY" "$work/out.log"; then
    xcrun simctl io "$UDID" screenshot "$work/screen.png" >/dev/null 2>&1 || true
fi
i=0
while [ $i -lt 300 ] && ! grep -q "^READY2" "$work/out.log"; do sleep 0.1; i=$((i + 1)); done
if grep -q "^READY2" "$work/out.log"; then
    xcrun simctl io "$UDID" screenshot "$work/screen2.png" >/dev/null 2>&1 || true
fi
wait $app || true
cat "$work/out.log"
fail=0
grep -q "^PASS" "$work/out.log" || fail=1
[ -z "$UX_IOS_SHOT" ] || { cp "$work/screen.png" "$UX_IOS_SHOT.png" 2>/dev/null; cp "$work/screen2.png" "$UX_IOS_SHOT-rsc.png" 2>/dev/null; } || true
[ $fail = 0 ] || { echo "== ios-native-state: FAILED =="; exit 1; }
echo "== ios-native-state: OK =="
