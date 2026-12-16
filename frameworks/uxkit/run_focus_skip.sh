#!/bin/sh
# run_focus_skip.sh -- the keyboard passes over what the user cannot see or use, and comes into a text
# view like any field: Tab and Shift-Tab skip hidden views, views in a hidden view and disabled ones;
# hiding or disabling the view with the keyboard moves it on; a text view between two fields is a stop,
# types a tab or moves on as it is set (UXTextView.setAcceptsTab), and Control-Tab leaves it.  The
# checks are focus_skip_body.xc's; AppKit's own Tab loop (here, or on UX_MAC_GUI_HOST) and the RichEdit's
# own Tab key under Wine, GTK's text view's and a UITextView's (in the simulator) are checked too.  Each leg skips when its platform is absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
. "$here/tools/ios_sim.sh" # ux_sim_boot / ux_sim_cleanup: shut down a simulator this script booted
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"; ux_sim_cleanup' EXIT
fails=0

if command -v wine >/dev/null 2>&1; then
  echo "== focus-skip (Win32): building for win64 =="
  if "$xcc" -A win64 -I "$here" -o "$work/test_win32_focus_skip.exe" "$here/test_win32_focus_skip.xc" -q; then
    got=$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;" timeout 90 wine test_win32_focus_skip.exe 2>/dev/null | tr -d '\r')
    printf '%s\n' "$got" | grep -a "FAIL\|PASS"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== focus-skip (Win32): OK ==" || { echo "== focus-skip (Win32): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== focus-skip (Win32): FAILED (build) =="; fails=1
  fi
else
  echo "== focus-skip (Win32): skipped (wine absent) =="
fi

case "$(uname)" in
Darwin)
  echo "== focus-skip (AppKit): building the shim + the test =="
  mkdir -p "$work/mac"
  if cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/mac/libUXAppKit.dylib" "$here/libUXAppKit.m" \
       -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/mac/libUXAppKit.dylib" &&
     XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_focus_skip.xc" \
       -Xlinker "$work/mac/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/mac/test_appkit_focus_skip" -q; then
    got=$(ux_mac_run -t 30 "$work/mac/test_appkit_focus_skip" 2>/dev/null) || true
    printf '%s\n' "$got" | grep -a "FAIL\|PASS"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== focus-skip (AppKit): OK ==" || { echo "== focus-skip (AppKit): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== focus-skip (AppKit): FAILED (build) =="; fails=1
  fi
  if pkg-config --exists gtk4 2>/dev/null; then
    echo "== focus-skip (GTK): building the shim + the test =="
    mkdir -p "$work/gtk"
    if cc -dynamiclib -install_name "$work/gtk/libUXGtk.dylib" "$here/libUXGtk.c" $(pkg-config --cflags --libs gtk4) -o "$work/gtk/libUXGtk.dylib" &&
       "$xcc" -A arm64 -I "$here" "$here/test_gtk_focus_skip.xc" -Xlinker "$work/gtk/libUXGtk.dylib" -o "$work/gtk/test_gtk_focus_skip" -q; then
      got=$(ux_mac_run -t 30 "$work/gtk/test_gtk_focus_skip" 2>/dev/null | grep -v Warning) || true
      printf '%s\n' "$got" | grep -a "FAIL\|PASS\|SKIP"
      printf '%s\n' "$got" | grep -aq '^PASS\|^SKIP' && echo "== focus-skip (GTK): OK ==" || { echo "== focus-skip (GTK): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
    else
      echo "== focus-skip (GTK): FAILED (build) =="; fails=1
    fi
  else
    echo "== focus-skip (GTK): skipped (no gtk4) =="
  fi
  if command -v xcrun >/dev/null && xcrun simctl list devices available 2>/dev/null | grep -q "iPhone"; then
    echo "== focus-skip (iOS): building the shim + the test for ios-sim =="
    mkdir -p "$work/ios"
    if xcrun -sdk iphonesimulator clang -target arm64-apple-ios15.0-simulator -fobjc-arc -fno-objc-msgsend-selector-stubs \
         -c "$here/libUXIos.m" -o "$work/ios/libUXIos.o" &&
       "$xcc" -A ios-sim -I "$here" "$here/test_ios_focus_skip.xc" -Xlinker "$work/ios/libUXIos.o" \
         -lobjc -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics -o "$work/ios/UXIosFocusSkip" -q; then
      APP="$work/ios/UXIosFocusSkip.app"; mkdir "$APP"
      cp "$work/ios/UXIosFocusSkip" "$APP/"
      cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.compile-xc.ios-focus-skip</string>
  <key>CFBundleExecutable</key><string>UXIosFocusSkip</string>
  <key>CFBundleName</key><string>UXIosFocusSkip</string>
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
      got=$(xcrun simctl launch --console-pty "$UDID" com.compile-xc.ios-focus-skip 2>&1 | tr -d '\r') || true
      xcrun simctl uninstall "$UDID" com.compile-xc.ios-focus-skip 2>/dev/null || true
      printf '%s\n' "$got" | grep -a "FAIL\|PASS"
      printf '%s\n' "$got" | grep -aq '^PASS' && echo "== focus-skip (iOS): OK ==" || { echo "== focus-skip (iOS): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
    else
      echo "== focus-skip (iOS): FAILED (build) =="; fails=1
    fi
  else
    echo "== focus-skip (iOS): skipped (no iPhone simulator) =="
  fi
  ;;
*) echo "== focus-skip (AppKit, GTK, iOS): skipped (not macOS) ==" ;;
esac
exit $fails
