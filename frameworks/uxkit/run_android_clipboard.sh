#!/bin/sh
# run_android_clipboard.sh — the `android-clipboard` gate: UXPasteboard.general() and ClipboardManager on the
# emulator: text both ways, another app's HTML, a styled copy's HTML (test_android_clipboard.xc).  Skips
# without the SDK or a device.
#
# The two-lib APK (see libUXAndroid.c's header), in one xcc line: the app lib is the pure xcc
# payload, its ux_and_* imports bound (--needed) against libUXAndroid.so, the NDK-built shim that
# Android loads first (--lib-name), which owns onCreate and delegates to the app lib's glue.  The
# bridge dex rides from tools/android/ (the committed bootstrap).
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-clipboard: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-clipboard: skipped (no device) =="; exit 0; }

work=$(mktemp -d); trap '"$ADB" shell am force-stop org.compile_xc.uxclipboard >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-clipboard: the shim (NDK), then the APK in one xcc line =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
# --needed binds the app lib's ux_and_* imports against the shim; --lib-name makes the shim the
# library Android loads first; the bridge dex rides from tools/android/.
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_clipboard.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" -o "$work/uxclipboard.apk" -q

echo "== android-clipboard: installing + launching =="
# A regenerated keystore signs with a new key, which Android refuses as an
# update of a package signed by the old one. Replace it rather than fail.
"$ADB" install -r "$work/uxclipboard.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxclipboard >/dev/null 2>&1
    "$ADB" install "$work/uxclipboard.apk" >/dev/null
}
"$ADB" logcat -c
"$ADB" shell wm dismiss-keyguard >/dev/null 2>&1 || true # Android answers clipboard reads only for the focused window
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxclipboard/android.app.NativeActivity >/dev/null 2>&1
sleep 12
out=$("$ADB" logcat -d -s xcapp uxkit)
echo "$out" | grep -v '^-' | tail -20
echo "$out" | grep -q "PASS:" || { echo "== android-clipboard: FAILED =="; exit 1; }
echo "== android-clipboard: OK =="
