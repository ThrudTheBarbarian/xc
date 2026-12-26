#!/bin/sh
# run_android_dark.sh — the `android-dark` gate: on the emulator, a window's ground follows night mode,
# at once and when the mode is switched while the app runs (test_android_dark.xc).  The mode is put back
# as it was.  Skips without the SDK or a device.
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
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-dark: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-dark: skipped (no device) =="; exit 0; }

work=$(mktemp -d); trap '"$ADB" shell am force-stop org.compile_xc.uxdark >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-dark: the shim (NDK), then the APK in one xcc line =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
# --needed binds the app lib's ux_and_* imports against the shim; --lib-name makes the shim the
# library Android loads first; the bridge dex rides from tools/android/.
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_dark.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" -o "$work/uxdark.apk" -q

echo "== android-dark: installing + launching =="
# A regenerated keystore signs with a new key, which Android refuses as an
# update of a package signed by the old one. Replace it rather than fail.
"$ADB" install -r "$work/uxdark.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxdark >/dev/null 2>&1
    "$ADB" install "$work/uxdark.apk" >/dev/null
}
was=$("$ADB" shell cmd uimode night 2>/dev/null | tr -d '\r' | sed 's/.*: *//')
trap '"$ADB" shell cmd uimode night "${was:-no}" >/dev/null 2>&1; "$ADB" shell am force-stop org.compile_xc.uxdark >/dev/null 2>&1; rm -rf "$work"' EXIT
"$ADB" shell cmd uimode night no >/dev/null 2>&1
sleep 2
"$ADB" logcat -c
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxdark/android.app.NativeActivity >/dev/null 2>&1
# the app says when it has looked at the day ground; then night mode goes on while it runs
for i in $(seq 1 20); do "$ADB" logcat -d -s xcapp | grep -q READY-FOR-NIGHT && break; sleep 1; done
"$ADB" shell cmd uimode night yes >/dev/null 2>&1
sleep 10
out=$("$ADB" logcat -d -s xcapp uxkit)
echo "$out" | grep -v '^-' | tail -20
echo "$out" | grep -q "PASS:" || { echo "== android-dark: FAILED =="; exit 1; }
echo "== android-dark: OK =="
