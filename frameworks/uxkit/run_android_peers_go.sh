#!/bin/sh
# run_android_peers_go.sh — the `android-peers-go` gate: native views (text views, tables, buttons, check
# boxes, fields, scroll views) taken out of a window are freed and their Views taken out of the hierarchy
# (peers_go_body.xc).  It reads the toolkit's tags in a log cleared as it starts, and stops the app on
# the way out.  Skips cleanly without an emulator.  The two-lib APK as in run_android_shield.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-peers-go: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-peers-go: skipped (no device) =="; exit 0; }

work=$(mktemp -d); trap '"$ADB" shell am force-stop org.compile_xc.uxpeersgo >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-peers-go: the shim (NDK), then the APK in one xcc line =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_peers_go.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" -o "$work/uxpeersgo.apk" -q

echo "== android-peers-go: installing + launching =="
"$ADB" install -r "$work/uxpeersgo.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxpeersgo >/dev/null 2>&1
    "$ADB" install "$work/uxpeersgo.apk" >/dev/null
}
"$ADB" logcat -c
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxpeersgo/android.app.NativeActivity >/dev/null 2>&1
out=
# the app may finish before its pid can be asked for, so its lines are found by the toolkit's own tags
# in the log cleared just before it started
for i in $(seq 1 150); do
  out=$("$ADB" logcat -d -s xcapp uxkit)
  echo "$out" | grep -qE "PASS:|FAIL:|quit rc=" && break
  sleep 1
done
echo "$out" | grep -v '^-' | grep -E 'ok |FAIL|PASS|freed' | sed 's/^.*xcapp *: //' | tail -20
echo "$out" | grep -q "PASS:" || { echo "== android-peers-go: FAILED =="; exit 1; }
echo "== android-peers-go: OK =="
