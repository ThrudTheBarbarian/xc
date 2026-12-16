#!/bin/sh
# run_android_clip_private.sh -- a private board in the clipboard's place (UXPasteboard.setGeneral) on the
# emulator: the fields and the text view cut, copy and paste through it on their text menu's items, and
# the system clipboard keeps what it had (test_android_clip_private.xc).  Skips cleanly when the SDK or a
# device is absent.  The APK is built as run_android_textview.sh builds its own.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-clip-private: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-clip-private: skipped (no device) =="; exit 0; }
work=$(mktemp -d); trap '"$ADB" shell am force-stop org.compile_xc.uxclippriv >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-clip-private: the shim (NDK), then the APK =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_clip_private.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" -o "$work/uxclippriv.apk" -q
echo "== android-clip-private: installing + launching =="
"$ADB" install -r "$work/uxclippriv.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxclippriv >/dev/null 2>&1
    "$ADB" install "$work/uxclippriv.apk" >/dev/null
}
"$ADB" logcat -c
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxclippriv/android.app.NativeActivity >/dev/null 2>&1
sleep 12
out=$("$ADB" logcat -d -s xcapp uxkit)
"$ADB" uninstall org.compile_xc.uxclippriv >/dev/null 2>&1 || true
echo "$out" | grep -v '^-' | tail -30
echo "$out" | grep -q "PASS:" || { echo "== android-clip-private: FAILED =="; exit 1; }
echo "== android-clip-private: OK =="
