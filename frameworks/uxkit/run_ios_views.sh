#!/bin/sh
# run_ios_views.sh — the `ios-views` gate: on the iOS simulator, a private window is covered while the
# app is away, a quiet button is the plain kind, a table and a scroll view in a scroll view go into its
# document, and a native control is cut to its clipping view (test_ios_views.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-views: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-views: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"; ux_sim_cleanup' EXIT
echo "== ios-views: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
# ONE xcc line: the in-house linker handles ios-sim now, so the clang stopgap
# (tools/ios_stopgap_link.sh, and the .s detour around bug 029) is gone -- which
# was that script's stated ambition.  It also fixes the link outright: the
# stopgap pulled in the MACOS runtime, which has no _xt_ios_fetch/_free/_log, so
# every iOS gate failed to link once the runtime split out into lib/xc/ios.
"$xcc" -A ios-sim -I "$here" "$here/test_ios_views.xc" \
    -Xlinker "$work/libUXIos.o" \
    -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosViews" -q

echo "== ios-views: bundling + launching =="
APP="$work/UXIosViews.app"; mkdir "$APP"
cp "$work/UXIosViews" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-views</string>
  <key>CFBundleExecutable</key><string>UXIosViews</string>
  <key>CFBundleName</key><string>UXIosViews</string>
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
out=$(xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-views 2>&1 | tee /dev/stderr) || true
echo "$out" | grep -q "^PASS" || { echo "== ios-views: FAILED =="; exit 1; }
echo "== ios-views: OK =="
