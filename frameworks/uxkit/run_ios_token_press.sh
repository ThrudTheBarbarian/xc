#!/bin/sh
# run_ios_token_press.sh — the `ios-token-press` gate, in the simulator: a press past a token field's
# tokens gives its text field the keyboard, in a second window opened as another closed; a press on a
# token still selects it.  A search field's magnifier and makeFirstResponder on a composite too.
# Skips cleanly when the simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-token-press: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-token-press: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d)
trap '[ -n "$UDID" ] && xcrun simctl uninstall "$UDID" com.compile-xc.ios-token-press 2>/dev/null; rm -rf "$work"; ux_sim_cleanup' EXIT
UDID=
echo "== ios-token-press: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
"$xcc" -A ios-sim -I "$here" "$here/test_ios_token_press.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosTokenPress" -q

echo "== ios-token-press: bundling + launching =="
APP="$work/UXIosTokenPress.app"; mkdir "$APP"
cp "$work/UXIosTokenPress" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-token-press</string>
  <key>CFBundleExecutable</key><string>UXIosTokenPress</string>
  <key>CFBundleName</key><string>UXIosTokenPress</string>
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
rm -f "$work/out.log"
xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-token-press >"$work/out.log" 2>&1 &
app=$!
wait $app || true
cat "$work/out.log"
fail=0
grep -q "^PASS" "$work/out.log" || fail=1
[ $fail = 0 ] || { echo "== ios-token-press: FAILED =="; exit 1; }
echo "== ios-token-press: OK =="
