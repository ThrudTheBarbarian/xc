#!/bin/sh
# run_clip_private.sh -- a private board in the clipboard's place (UXPasteboard.setGeneral): the native
# text controls -- two fields and a text view -- cut, copy and paste through it on their own keys or
# edit menu, the system clipboard keeps what it had, what the app writes to the board a native paste
# reads, and setGeneral(nil) gives the native controls the system clipboard back.  The checks are
# clip_private_body.xc's, on Win32 (under Wine), GTK (here, or on UX_MAC_GUI_HOST) and iOS (in the
# simulator).  AppKit's run in run_appkit_clipboard.sh, the web's in run_web_clip_private.sh and Android's
# in run_android_clip_private.sh.  Each leg skips when its platform is absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"; ux_sim_cleanup' EXIT
fails=0

if command -v wine >/dev/null 2>&1; then
  echo "== clip-private (Win32): building for win64 =="
  if "$xcc" -A win64 -I "$here" -o "$work/test_win32_clip_private.exe" "$here/test_win32_clip_private.xc" -q; then
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 90 wine test_win32_clip_private.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got" | grep -a "FAIL\|PASS"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== clip-private (Win32): OK ==" || { echo "== clip-private (Win32): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== clip-private (Win32): FAILED (build) =="; fails=1
  fi
else
  echo "== clip-private (Win32): skipped (wine absent) =="
fi

case "$(uname)" in
Darwin)
  if pkg-config --exists gtk4 2>/dev/null; then
    echo "== clip-private (GTK): building the shim + the test =="
    mkdir -p "$work/gtk"
    if cc -dynamiclib -install_name "$work/gtk/libUXGtk.dylib" "$here/libUXGtk.c" $(pkg-config --cflags --libs gtk4) -o "$work/gtk/libUXGtk.dylib" &&
       "$xcc" -A arm64 -I "$here" "$here/test_gtk_clip_private.xc" -Xlinker "$work/gtk/libUXGtk.dylib" -o "$work/gtk/test_gtk_clip_private" -q; then
      got=$(ux_mac_run -t 30 "$work/gtk/test_gtk_clip_private" 2>/dev/null | grep -v Warning) || true
      printf '%s\n' "$got" | grep -a "FAIL\|PASS\|SKIP"
      printf '%s\n' "$got" | grep -aq '^PASS\|^SKIP' && echo "== clip-private (GTK): OK ==" || { echo "== clip-private (GTK): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
    else
      echo "== clip-private (GTK): FAILED (build) =="; fails=1
    fi
  else
    echo "== clip-private (GTK): skipped (no gtk4) =="
  fi
  if command -v xcrun >/dev/null && xcrun simctl list devices available 2>/dev/null | grep -q "iPhone"; then
    echo "== clip-private (iOS): building the shim + the test for ios-sim =="
    mkdir -p "$work/ios"
    if xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
         -c "$here/libUXIos.m" -o "$work/ios/libUXIos.o" &&
       "$xcc" -A ios-sim -I "$here" "$here/test_ios_clip_private.xc" -Xlinker "$work/ios/libUXIos.o" \
         -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics -o "$work/ios/UXIosClipPriv" -q; then
      APP="$work/ios/UXIosClipPriv.app"; mkdir "$APP"
      cp "$work/ios/UXIosClipPriv" "$APP/"
      cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-clip-private</string>
  <key>CFBundleExecutable</key><string>UXIosClipPriv</string>
  <key>CFBundleName</key><string>UXIosClipPriv</string>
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
      got=$(xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-clip-private 2>&1 | tr -d '\r') || true
      xcrun simctl uninstall "$UDID" com.compile-xc.ios-clip-private 2>/dev/null || true
      printf '%s\n' "$got" | grep -a "FAIL\|PASS"
      printf '%s\n' "$got" | grep -aq '^PASS' && echo "== clip-private (iOS): OK ==" || { echo "== clip-private (iOS): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
    else
      echo "== clip-private (iOS): FAILED (build) =="; fails=1
    fi
  else
    echo "== clip-private (iOS): skipped (no iPhone simulator) =="
  fi
  ;;
*) echo "== clip-private (GTK, iOS): skipped (not macOS) ==" ;;
esac
exit $fails
