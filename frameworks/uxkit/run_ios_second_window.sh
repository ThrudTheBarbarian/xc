#!/bin/sh
# run_ios_second_window.sh — the `ios-second-window` gate: a second window over the first in the
# simulator: its filled buttons enabled and in the tint (natively, in UXWindow.snapshot and in a
# simulator screenshot), its UXHTMLView's page in the snapshot, the first window right after it closes.
# Skips cleanly when the simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-second-window: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-second-window: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d)
trap '[ -n "$UDID" ] && xcrun simctl uninstall "$UDID" com.compile-xc.ios-second-window 2>/dev/null; rm -rf "$work"; ux_sim_cleanup' EXIT
UDID=
echo "== ios-second-window: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
"$xcc" -A ios-sim -I "$here" "$here/test_ios_second_window.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosSecondWindow" -q

echo "== ios-second-window: bundling + launching =="
APP="$work/UXIosSecondWindow.app"; mkdir "$APP"
cp "$work/UXIosSecondWindow" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-second-window</string>
  <key>CFBundleExecutable</key><string>UXIosSecondWindow</string>
  <key>CFBundleName</key><string>UXIosSecondWindow</string>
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
# Four times: a second window over the first; one opened while a sheet is up over the first, its
# snapshot taken in the turn its page was set; one opened, checked and photographed in the turn a
# popover (a half sheet on a phone) over the first was closed, with no return to the run loop between;
# and the same with the popover opened, photographed and closed in that turn too.
# UX_VARIANTS picks some of them.  Each holds the second window up for a moment after
# "READY": the screen as the user sees it.
fail=0
for variant in ${UX_VARIANTS:-plain sheet-open-now popover popover-turn}; do
    echo "-- $variant"
    rm -f "$work/out.log" "$work/screen.png"
    if [ $variant = plain ]; then
        xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-second-window >"$work/out.log" 2>&1 &
    else
        SIMCTL_CHILD_UX_VARIANT=$variant xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-second-window >"$work/out.log" 2>&1 &
    fi
    app=$!
    i=0
    while [ $i -lt 300 ] && ! grep -q "^READY" "$work/out.log"; do sleep 0.1; i=$((i + 1)); done
    if grep -q "^READY" "$work/out.log"; then
        xcrun simctl io "$UDID" screenshot "$work/screen.png" >/dev/null 2>&1 || true
    fi
    wait $app || true
    cat "$work/out.log"
    grep -q "^PASS" "$work/out.log" || fail=1
    if [ -s "$work/screen.png" ] && python3 -I "$here/tools/ios_shot_blue.py" "$work/screen.png"; then
        echo "  ok   screenshot: the second window's buttons are blue on screen"
    else
        echo "  FAIL screenshot: the second window's buttons are not blue on screen"; fail=1
    fi
    [ -z "$UX_IOS_SHOT" ] || cp "$work/screen.png" "$UX_IOS_SHOT-$variant.png" 2>/dev/null || true
done
[ $fail = 0 ] || { echo "== ios-second-window: FAILED =="; exit 1; }
echo "== ios-second-window: OK =="
