#!/bin/sh
# run_android_qrscan.sh — the `android-qrscan` gate: UXQRScanner (UXCamera on Camera2) on the emulator.
# The APK declares CAMERA (--uses-permission) and the gate grants it, as a user's Allow would; the back
# camera looks into the emulator's virtual scene, where the gate also hangs a QR code of 64 binary bytes
# (virtualscene-image, tools/qr/qr_y4m.xc), though the camera's default view does not take it in.  Real
# frames must come, upright, and the camera close when stopped.  Then once more, built with
# UX_QR_EXPECT_DENIED and the permission refused for good: the app hears it.  Skips cleanly
# when the SDK or a device is absent; needs an AVD whose back camera is the virtual scene.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-qrscan: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-qrscan: skipped (no device) =="; exit 0; }
PKG=org.compile_xc.uxqrscan
work=$(mktemp -d); trap '"$ADB" shell am force-stop $PKG >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-qrscan: the shim (NDK), the poster, then the APKs =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
"$xcc" -I "$here" "$here/tools/qr/qr_y4m.xc" -o "$work/qr_y4m" -q
UX_QR_RAW="$work/poster.raw" "$work/qr_y4m"
python3 -I "$here/tools/qr/raw_png.py" "$work/poster.raw" "$work/poster.png"
"$ADB" emu virtualscene-image wall "$work/poster.png" >/dev/null
"$ADB" emu virtualscene-image table "$work/poster.png" >/dev/null
for mode in allowed denied; do
    def=; [ $mode = denied ] && def="-D UX_QR_EXPECT_DENIED"
    "$xcc" -A android --emit-apk -I "$here" $def "$here/test_android_qrscan.xc" \
        --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
        --with-dex "$here/tools/android/classes.dex" --uses-permission CAMERA -o "$work/uxqrscan.apk" -q 2>/dev/null
    echo "== android-qrscan: the camera $mode =="
    "$ADB" uninstall $PKG >/dev/null 2>&1 || true
    "$ADB" install "$work/uxqrscan.apk" >/dev/null
    if [ $mode = allowed ]; then
        "$ADB" shell pm grant $PKG android.permission.CAMERA
    else
        # refused for good: the request answers at once, with no dialog
        "$ADB" shell pm revoke $PKG android.permission.CAMERA 2>/dev/null || true
        "$ADB" shell pm set-permission-flags $PKG android.permission.CAMERA user-fixed
    fi
    "$ADB" logcat -c
    "$ADB" shell am start -S --activity-clear-task -n $PKG/android.app.NativeActivity >/dev/null 2>&1
    for i in $(seq 1 ${UX_QR_WAIT:-40}); do
        "$ADB" logcat -d -s xcapp | grep -qE "PASS:|FAIL" && break
        sleep 2
    done
    out=$("$ADB" logcat -d -s xcapp uxkit)
    echo "$out" | grep -v '^-' | sed 's/^.*xcapp *: //' | tail -14
    echo "$out" | grep -q "PASS:" || { echo "== android-qrscan: FAILED =="; exit 1; }
    "$ADB" shell am force-stop $PKG
done
echo "== android-qrscan: OK =="
