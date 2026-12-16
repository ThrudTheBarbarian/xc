#!/bin/sh
# run_ios_rule_editor_shots.sh — UXRuleEditor at a phone's widths in the iOS simulator
# (test_rule_editor_shots.xc): the same rule at 340 and 380, each line in two rows, written as
# rules-ios-340.png and rules-ios-380.png in the directory given (default: here) for a person to look at.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
out=$(cd "${1:-$here}" && pwd)
command -v xcrun >/dev/null || { echo "== ios-rule-editor-shots: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-rule-editor-shots: skipped (no iPhone simulator) =="; exit 0; }
work=$(mktemp -d); trap 'xcrun simctl uninstall "$UDID" com.compile-xc.ios-rule-shots 2>/dev/null || true; rm -rf "$work"; ux_sim_cleanup' EXIT
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
"$xcc" -A ios-sim -I "$here" "$here/test_rule_editor_shots.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosRuleShots" -q
APP="$work/UXIosRuleShots.app"; mkdir "$APP"
cp "$work/UXIosRuleShots" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-rule-shots</string>
  <key>CFBundleExecutable</key><string>UXIosRuleShots</string>
  <key>CFBundleName</key><string>UXIosRuleShots</string>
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
res=$(SIMCTL_CHILD_RULE_SHOTS_DIR="$out" xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-rule-shots 2>&1) || true
printf '%s\n' "$res"
printf '%s\n' "$res" | grep -q "^PASS" && echo "== ios-rule-editor-shots: OK ($out/rules-ios-340.png, rules-ios-380.png) ==" || { echo "== ios-rule-editor-shots: FAILED =="; exit 1; }
