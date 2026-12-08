#!/bin/sh
# run_appkit_qrscan.sh -- UXQRScanner (UXCamera on AVFoundation) on macOS (test_appkit_qrscan.xc).
# The camera needs an app bundle with NSCameraUsageDescription, so the test is built into
# UXKitCameraTest.app (org.compile-xc.uxkit.camera-test) and run from it, on UX_MAC_GUI_HOST (build.env,
# a Mac with a camera) or here.  The first run shows the system's camera prompt on that Mac's screen:
# click OK (Allow) once and macOS remembers it for the bundle.
set -e
here=$(cd "$(dirname "$0")" && pwd)
_root=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-qrscan: skipped (not macOS) =="; exit 0 ;; esac
# A fixed folder, not a fresh one: the program records the path it was linked against, and macOS keeps
# the camera permission of an ad-hoc signed app by its executable's hash, so the same test must build
# to the same bytes for the person's Allow to last.
work="${TMPDIR:-/tmp}/uxkit-camera-test"
rm -rf "$work"; mkdir -p "$work"; trap 'rm -rf "$work"' EXIT
APP="$work/UXKitCameraTest.app"
mkdir -p "$APP/Contents/MacOS"
echo "== appkit-qrscan: building the shim + the test into an app bundle =="
# The shim lives OUTSIDE the bundle, in uxkit-test-libs beside it: a change to the shim then leaves the
# signed bundle as it was, and macOS keeps the person's Allow across shim changes.
LIBS="$work/uxkit-test-libs"
mkdir -p "$LIBS"
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name @executable_path/../../../uxkit-test-libs/libUXAppKit.dylib \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$LIBS/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_qrscan.xc" -Xlinker "$LIBS/libUXAppKit.dylib" \
    -framework Cocoa -framework OpenGL -o "$APP/Contents/MacOS/UXKitCameraTest" -q
# (the program records the shim by the path it was linked from; the runtime library goes inside the
# bundle, so the bundle runs on a Mac without this xcc)
install_name_tool -change "$LIBS/libUXAppKit.dylib" @executable_path/../../../uxkit-test-libs/libUXAppKit.dylib "$APP/Contents/MacOS/UXKitCameraTest"
_rt=$(otool -l "$APP/Contents/MacOS/UXKitCameraTest" | awk '/LC_RPATH/ { r = 1 } r && $1 == "path" { print $2; r = 0 }' |
    while read -r _p; do [ -f "$_p/libRuntime.dylib" ] && { echo "$_p/libRuntime.dylib"; break; }; done) || true
if [ -n "$_rt" ]; then
    cp "$_rt" "$APP/Contents/MacOS/"
    install_name_tool -add_rpath @executable_path "$APP/Contents/MacOS/UXKitCameraTest" 2>/dev/null || true
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>org.compile-xc.uxkit.camera-test</string>
  <key>CFBundleExecutable</key><string>UXKitCameraTest</string>
  <key>CFBundleName</key><string>UXKit Camera Test</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>NSCameraUsageDescription</key><string>The UXKit camera test reads QR codes.</string>
</dict>
</plist>
PLIST
codesign -s - --force --deep "$APP" >/dev/null 2>&1 || true
echo "== appkit-qrscan: running (a person allows it the first time) =="
if [ -z "${UX_MAC_GUI_HOST:-}" ] || [ "$UX_MAC_GUI_HOST" = local ]; then
    out=$(timeout 620 "$APP/Contents/MacOS/UXKitCameraTest" 2>&1) || true
else
    # In ~/Applications, registered with LaunchServices, and opened through it (not run from the ssh
    # shell): macOS answers "Notifications are not allowed for this application", without asking, for a
    # bundle run from a temporary folder or as a bare process.  The same place each run, so the
    # permission given once is kept.
    r='$HOME/Applications'
    LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "mkdir -p $r && rm -rf $r/UXKitCameraTest.app $r/uxkit-test-libs" || true
    scp -qr "$APP" "$LIBS" "$UX_MAC_GUI_HOST:Applications/"
    # (a watchdog in place of timeout(1), which a stock Mac has not)
    out=$(ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "$LSREG -f $r/UXKitCameraTest.app; t=\$(mktemp); open -W -n --env UX_CAMERA_DEBUG=1 ${UX_QR_HOLD:+--env UX_QR_HOLD=1 }--stdout \$t --stderr \$t $r/UXKitCameraTest.app & p=\$!; (sleep 620; kill \$p 2>/dev/null; pkill -x UXKitCameraTest) >/dev/null 2>&1 & w=\$!; wait \$p; kill \$w 2>/dev/null; cat \$t; rm -f \$t" 2>&1) || true
fi
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-qrscan: FAIL =="; exit 1; }
echo "== appkit-qrscan: OK =="
