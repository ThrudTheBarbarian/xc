#!/bin/sh
# run_android_rotate.sh -- the `android-rotate` gate: a real rotation and a real night-mode switch on
# the emulator while the app runs.  The APK's manifest lists them as handled (configChanges), so the
# activity is kept: the window must follow the new screen and the app hear the appearance, and the
# program must start once.  Skips cleanly when the SDK or a device is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-rotate: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-rotate: skipped (no device) =="; exit 0; }

restore() {
    "$ADB" shell am force-stop org.compile_xc.uxrotate >/dev/null 2>&1
    "$ADB" shell settings put system user_rotation 0 >/dev/null 2>&1
    "$ADB" shell settings put system accelerometer_rotation "${was_auto:-1}" >/dev/null 2>&1
    "$ADB" shell cmd uimode night no >/dev/null 2>&1
}
work=$(mktemp -d); trap 'restore; rm -rf "$work"' EXIT
was_auto=$("$ADB" shell settings get system accelerometer_rotation | tr -d '\r')
echo "== android-rotate: the shim (NDK), then the APK =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_rotate.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" -o "$work/uxrotate.apk" -q 2>/dev/null

"$ADB" shell settings put system accelerometer_rotation 0 >/dev/null
"$ADB" shell settings put system user_rotation 0 >/dev/null
"$ADB" shell cmd uimode night no >/dev/null
"$ADB" install -r "$work/uxrotate.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxrotate >/dev/null 2>&1
    "$ADB" install "$work/uxrotate.apk" >/dev/null
}
"$ADB" logcat -c
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxrotate/android.app.NativeActivity >/dev/null 2>&1
sleep 8
echo "== android-rotate: turning the screen, then back; night mode on, then off =="
"$ADB" shell settings put system user_rotation 1 >/dev/null; sleep 4
"$ADB" shell settings put system user_rotation 0 >/dev/null; sleep 4
"$ADB" shell cmd uimode night yes >/dev/null; sleep 4
"$ADB" shell cmd uimode night no >/dev/null; sleep 16
out=$("$ADB" logcat -d -s xcapp)
echo "$out" | grep -E "rotate test|\(|ok|FAIL|PASS" | grep -v "^-"
starts=$(echo "$out" | grep -c "== rotate test: start" || true)
[ "$starts" = 1 ] || { echo "== android-rotate: FAILED (the program started $starts times: the activity was made again) =="; exit 1; }
echo "$out" | grep -q "PASS:" || { echo "== android-rotate: FAILED =="; exit 1; }
echo "== android-rotate: OK =="
