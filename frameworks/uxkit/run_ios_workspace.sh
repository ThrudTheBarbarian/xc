#!/bin/sh
# run_ios_workspace.sh — the `ios-workspace` gate, in the simulator: UXWorkspace.openFile offers iOS's
# "Open in" menu for a file the app wrote (its answer is whether the menu was presented), and a missing
# file is false.  Skips cleanly when the simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-workspace: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-workspace: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d)
trap '[ -n "$UDID" ] && xcrun simctl uninstall "$UDID" com.compile-xc.ios-workspace 2>/dev/null; rm -rf "$work"; ux_sim_cleanup' EXIT
UDID=
echo "== ios-workspace: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
"$xcc" -A ios-sim -I "$here" "$here/test_ios_workspace.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosWorkspace" -q

echo "== ios-workspace: bundling + launching =="
APP="$work/UXIosWorkspace.app"; mkdir "$APP"
cp "$work/UXIosWorkspace" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-workspace</string>
  <key>CFBundleExecutable</key><string>UXIosWorkspace</string>
  <key>CFBundleName</key><string>UXIosWorkspace</string>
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
xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-workspace >"$work/out.log" 2>&1 &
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
[ -z "$UX_IOS_SHOT" ] || cp "$work/screen.png" "$UX_IOS_SHOT.png" 2>/dev/null || true
[ $fail = 0 ] || { echo "== ios-workspace: FAILED =="; exit 1; }
echo "== ios-workspace: OK =="
