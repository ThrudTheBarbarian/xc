#!/bin/sh
# run_android_print.sh -- the `android-print` gate: UXPrint on the emulator.  A drawn view and an HTML page
# are saved as PDFs with no dialog; then each opens the system print dialog, which this script dismisses
# with Back as a user would, and the jobs must report cancelled.  Skips cleanly when the SDK or a device
# is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-print: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-print: skipped (no device) =="; exit 0; }

work=$(mktemp -d); trap '"$ADB" shell am force-stop org.compile_xc.uxprint >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-print: the shim (NDK), then the APK =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_print.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" -o "$work/uxprint.apk" -q 2>/dev/null
"$ADB" install -r "$work/uxprint.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxprint >/dev/null 2>&1
    "$ADB" install "$work/uxprint.apk" >/dev/null
}
"$ADB" logcat -c
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxprint/android.app.NativeActivity >/dev/null 2>&1
# wait for a line in the app's log (up to $2 seconds)
waitlog() {
    i=0
    while [ $i -lt "$2" ]; do
        "$ADB" logcat -d -s xcapp | grep -q "$1" && return 0
        sleep 1; i=$((i + 1))
    done
    return 1
}
for d in "view dialog" "page dialog"; do
    waitlog "== print test: $d" 40 || break
    sleep 5 # the print dialog opens (the system's print spooler)
    echo "== android-print: Back at the $d =="
    "$ADB" shell input keyevent KEYCODE_BACK >/dev/null
done
waitlog "PASS:\|FAIL:" 40 || true
out=$("$ADB" logcat -d -s xcapp)
echo "$out" | grep -E "print test|\(|ok|FAIL|PASS" | grep -v "^-"
echo "$out" | grep -q "PASS:" || { echo "== android-print: FAILED =="; exit 1; }
echo "== android-print: OK =="
