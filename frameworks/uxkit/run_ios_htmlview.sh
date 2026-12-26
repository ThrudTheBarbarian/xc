#!/bin/sh
# run_ios_htmlview.sh — the `ios-htmlview` gate: UXHTMLView as a sandboxed WKWebView in the simulator.
# A local listener (tools/net_canary.py; the simulator shares this Mac's loopback) stands in for the
# network; the page names it in an image, a style sheet, a frame, a refresh, a preconnect and a link
# that is clicked, and it must see no connection at all.
# Skips cleanly when the simulator toolchain is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
command -v xcrun >/dev/null || { echo "== ios-htmlview: skipped (no xcrun) =="; exit 0; }
xcrun simctl list devices available 2>/dev/null | grep -q "iPhone" || { echo "== ios-htmlview: skipped (no iPhone simulator) =="; exit 0; }

work=$(mktemp -d)
srv=
trap '[ -n "$srv" ] && kill "$srv" 2>/dev/null; rm -rf "$work"; ux_sim_cleanup' EXIT
echo "== ios-htmlview: building the shim + the test for ios-sim =="
xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
    -c "$here/libUXIos.m" -o "$work/libUXIos.o"
# One in-house link: the ObjC shell object merges in, the frameworks and
# libobjc bind through the SDK's .tbd stubs. No clang link, no stopgap —
# compiler bugs 138/140 (uxkit 027/028/029) closed 2026-09-04.
"$xcc" -A ios-sim -I "$here" "$here/test_ios_htmlview.xc" -Xlinker "$work/libUXIos.o" \
    -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
    -o "$work/UXIosHtmlView" -q

echo "== ios-htmlview: bundling + launching =="
APP="$work/UXIosHtmlView.app"; mkdir "$APP"
cp "$work/UXIosHtmlView" "$APP/"
cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-htmlview</string>
  <key>CFBundleExecutable</key><string>UXIosHtmlView</string>
  <key>CFBundleName</key><string>UXIosHtmlView</string>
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
port=$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -I "$here/tools/net_canary.py" 127.0.0.1 "$port" >"$work/net.log" 2>&1 &
srv=$!
sleep 1
out=$(SIMCTL_CHILD_UX_HTML_NET="http://127.0.0.1:$port/" xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-htmlview 2>&1 | tee /dev/stderr) || true
fail=0
echo "$out" | grep -q "^PASS" || fail=1
if grep -q '^connect\|^request' "$work/net.log"; then
    echo "  FAIL the page reached the network:"; sed 's/^/    /' "$work/net.log"; fail=1
else
    echo "  ok   nothing reached the network"
fi
[ $fail = 0 ] || { echo "== ios-htmlview: FAILED =="; exit 1; }
echo "== ios-htmlview: OK =="
