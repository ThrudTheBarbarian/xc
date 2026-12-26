#!/bin/sh
# run_ios_labels.sh — the `ios-labels` gate: on the iOS simulator, a label's alignment reaches the
# UILabel, a checkbox made while hidden shows its title, and labels are drawn at the size they are
# measured at (test_ios_labels.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-labels: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-labels: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"; ux_sim_cleanup' EXIT
echo "== ios-labels: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
# ONE xcc line: the in-house linker handles ios-sim now, so the clang stopgap
# (tools/ios_stopgap_link.sh, and the .s detour around bug 029) is gone -- which
# was that script's stated ambition.  It also fixes the link outright: the
# stopgap pulled in the MACOS runtime, which has no _xt_ios_fetch/_free/_log, so
# every iOS gate failed to link once the runtime split out into lib/xc/ios.
"$xcc" -A ios-sim -I "$here" "$here/test_ios_labels.xc" \
    -Xlinker "$work/libUXIos.o" \
    -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosLabels" -q

echo "== ios-labels: bundling + launching =="
APP="$work/UXIosLabels.app"; mkdir "$APP"
cp "$work/UXIosLabels" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-labels</string>
  <key>CFBundleExecutable</key><string>UXIosLabels</string>
  <key>CFBundleName</key><string>UXIosLabels</string>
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
out=$(xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-labels 2>&1 | tee /dev/stderr) || true
echo "$out" | grep -q "^PASS" || { echo "== ios-labels: FAILED =="; exit 1; }
echo "== ios-labels: OK =="
