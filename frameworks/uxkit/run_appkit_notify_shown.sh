#!/bin/sh
# run_appkit_notify_shown.sh -- a notification that really shows on macOS (test_appkit_notify_shown.xc).
# The notification centre needs an app bundle, so the test is built into UXKitNotifyTest.app
# (org.compile-xc.uxkit.notify-test) and run from it, on UX_MAC_GUI_HOST (build.env) or here.  It needs
# the permission, which only a person grants: the first run shows the system's prompt on that Mac's
# screen; click Allow once and macOS remembers it for the bundle.
set -e
here=$(cd "$(dirname "$0")" && pwd)
_root=$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-notify-shown: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
APP="$work/UXKitNotifyTest.app"
mkdir -p "$APP/Contents/MacOS"
echo "== appkit-notify-shown: building the shim + the test into an app bundle =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name @executable_path/libUXAppKit.dylib \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$APP/Contents/MacOS/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_notify_shown.xc" -Xlinker "$APP/Contents/MacOS/libUXAppKit.dylib" \
    -framework Cocoa -framework OpenGL -o "$APP/Contents/MacOS/UXKitNotifyTest" -q
# (the program records the shim by the path it was linked from; inside the bundle it is beside the
# program, and the runtime library goes there too, so the bundle runs on a Mac without this xcc)
install_name_tool -change "$APP/Contents/MacOS/libUXAppKit.dylib" @executable_path/libUXAppKit.dylib "$APP/Contents/MacOS/UXKitNotifyTest"
_rt=$(otool -l "$APP/Contents/MacOS/UXKitNotifyTest" | awk '/LC_RPATH/ { r = 1 } r && $1 == "path" { print $2; r = 0 }' |
    while read -r _p; do [ -f "$_p/libRuntime.dylib" ] && { echo "$_p/libRuntime.dylib"; break; }; done) || true
if [ -n "$_rt" ]; then
    cp "$_rt" "$APP/Contents/MacOS/"
    install_name_tool -add_rpath @executable_path "$APP/Contents/MacOS/UXKitNotifyTest" 2>/dev/null || true
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>org.compile-xc.uxkit.notify-test</string>
  <key>CFBundleExecutable</key><string>UXKitNotifyTest</string>
  <key>CFBundleName</key><string>UXKit Notify Test</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
PLIST
codesign -s - --force --deep "$APP" >/dev/null 2>&1 || true
echo "== appkit-notify-shown: running (a person allows it the first time) =="
if [ -z "${UX_MAC_GUI_HOST:-}" ] || [ "$UX_MAC_GUI_HOST" = local ]; then
    out=$(timeout 620 "$APP/Contents/MacOS/UXKitNotifyTest" 2>&1) || true
else
    # In ~/Applications, registered with LaunchServices, and opened through it (not run from the ssh
    # shell): macOS answers "Notifications are not allowed for this application", without asking, for a
    # bundle run from a temporary folder or as a bare process.  The same place each run, so the
    # permission given once is kept.
    r='$HOME/Applications'
    LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "mkdir -p $r && rm -rf $r/UXKitNotifyTest.app" || true
    scp -qr "$APP" "$UX_MAC_GUI_HOST:Applications/"
    # (a watchdog in place of timeout(1), which a stock Mac has not)
    out=$(ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "$LSREG -f $r/UXKitNotifyTest.app; t=\$(mktemp); open -W -n --env UX_NOTIFY_DEBUG=1 --stdout \$t --stderr \$t $r/UXKitNotifyTest.app & p=\$!; (sleep 620; kill \$p 2>/dev/null; pkill -x UXKitNotifyTest) >/dev/null 2>&1 & w=\$!; wait \$p; kill \$w 2>/dev/null; cat \$t; rm -f \$t" 2>&1) || true
fi
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-notify-shown: FAIL =="; exit 1; }
echo "== appkit-notify-shown: OK =="
