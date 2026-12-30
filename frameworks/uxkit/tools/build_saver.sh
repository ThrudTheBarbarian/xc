#!/bin/sh
# build_saver.sh — build a macOS .saver bundle that shows the content of a running UXKit app
# (UXScreenSaverHost.bridge, UXScreenSaver.xc):
#
#     sh tools/build_saver.sh <out.saver> <ident> [name] [--sign <identity>]
#
# The bundle's view is UXSaverView.m (a ScreenSaverView, compiled here with clang); <ident> names
# both the app's bridge (UXScreenSaverHost.bridge(ident).start()) and the bundle's UXSaverBridge
# Info.plist key, and the bridge file ~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge
# the view finds it by.  <name> is the bundle's display name (default: ident).  Install the .saver
# in ~/Library/Screen Savers.  Without --sign the bundle is signed ad hoc (enough for the test
# harness); a bundle handed to other people must carry a Developer ID signature with the hardened
# runtime and be notarised, like the app.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
if [ $# -lt 2 ]; then
  echo "usage: build_saver.sh <out.saver> <ident> [name] [--sign <identity>]" >&2
  exit 2
fi
out=$1
ident=$2
shift 2
name=$ident
sign=-
while [ $# -gt 0 ]; do
  case "$1" in
    --sign) sign=$2; shift 2 ;;
    *) name=$1; shift ;;
  esac
done
if [ "$(uname -s)" != Darwin ]; then
  echo "build_saver: a macOS .saver bundle needs macOS (Darwin)" >&2
  exit 1
fi
case "$out" in *.saver) ;; *) out=$out.saver ;; esac
rm -rf "$out"
mkdir -p "$out/Contents/MacOS"
clang -bundle -fobjc-arc -O2 -Wall -mmacosx-version-min=11.0 \
  -arch arm64 -arch x86_64 \
  -framework Cocoa -framework ScreenSaver \
  "$here/UXSaverView.m" -o "$out/Contents/MacOS/UXSaverView"
cat > "$out/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>com.uxkit.saver.$ident</string>
	<key>CFBundleName</key>
	<string>$name</string>
	<key>CFBundleDisplayName</key>
	<string>$name</string>
	<key>CFBundleExecutable</key>
	<string>UXSaverView</string>
	<key>CFBundlePackageType</key>
	<string>BNDL</string>
	<key>CFBundleVersion</key>
	<string>1.0</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>NSPrincipalClass</key>
	<string>UXSaverView</string>
	<key>UXSaverBridge</key>
	<string>$ident</string>
</dict>
</plist>
EOF
if [ "$sign" = - ]; then
  codesign --force --sign - "$out"
else
  codesign --force --options runtime --timestamp --sign "$sign" "$out"
fi
echo "build_saver: $out ($ident)"
