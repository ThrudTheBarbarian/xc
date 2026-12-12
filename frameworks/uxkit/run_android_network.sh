#!/bin/sh
# run_android_network.sh — the `android-network` gate: NetworkMonitor through UXKit's Android driver
# (ConnectivityManager).  The app logs each path; this turns Wi-Fi and mobile data off, then Wi-Fi back
# on, and checks the paths: the first at once and satisfied, an unsatisfied one when both are off, a
# satisfied Wi-Fi one when Wi-Fi is back.  The network is put back as it was at the end.  Skips cleanly
# when the SDK or a device is absent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"
NDKBIN=$(ls -d "$A"/ndk/*/toolchains/llvm/prebuilt/*/bin 2>/dev/null | sort -V | tail -1)
{ [ -n "$NDKBIN" ] && [ -x "$ADB" ]; } || { echo "== android-network: skipped (no SDK/NDK) =="; exit 0; }
"$ADB" get-state >/dev/null 2>&1 || { echo "== android-network: skipped (no device) =="; exit 0; }

work=$(mktemp -d)
restore() { "$ADB" shell svc wifi enable >/dev/null 2>&1; "$ADB" shell svc data enable >/dev/null 2>&1; }
trap 'restore; "$ADB" shell am force-stop org.compile_xc.uxnetwork >/dev/null 2>&1; rm -rf "$work"' EXIT
echo "== android-network: the shim (NDK), then the APK in one xcc line =="
"$NDKBIN/aarch64-linux-android26-clang" -shared -fPIC -Wl,-soname,libUXAndroid.so \
    "$here/libUXAndroid.c" -llog -landroid -o "$work/libUXAndroid.so"
"$xcc" -A android --emit-apk -I "$here" "$here/test_android_network.xc" \
    --needed libUXAndroid.so --with-lib "$work/libUXAndroid.so" --lib-name UXAndroid \
    --with-dex "$here/tools/android/classes.dex" --uses-permission ACCESS_NETWORK_STATE \
    -o "$work/uxnetwork.apk" -q 2>/dev/null

echo "== android-network: installing + launching =="
"$ADB" install -r "$work/uxnetwork.apk" >/dev/null 2>&1 || {
    "$ADB" uninstall org.compile_xc.uxnetwork >/dev/null 2>&1
    "$ADB" install "$work/uxnetwork.apk" >/dev/null
}
restore
sleep 3
"$ADB" logcat -c
"$ADB" shell am start -S --activity-clear-task -n org.compile_xc.uxnetwork/android.app.NativeActivity >/dev/null 2>&1
sleep 8
"$ADB" shell svc wifi disable; "$ADB" shell svc data disable
sleep 8
"$ADB" shell svc wifi enable
sleep 12
out=$("$ADB" logcat -d -s xcapp | grep -E "PATH|STARTED|DONE" | sed 's/^.*xcapp *: //')
echo "$out"
first=$(echo "$out" | grep "^PATH 1:" | head -1)
fail=0
echo "$first" | grep -q "satisfied 1" || { echo "  FAIL the first path, at once and satisfied"; fail=1; }
echo "$out" | grep -q "satisfied 0 expensive 0 constrained 0 interfaces 0" || { echo "  FAIL an unsatisfied path with Wi-Fi and data off"; fail=1; }
last=$(echo "$out" | grep "^PATH" | tail -1)
echo "$last" | grep -q "satisfied 1" && [ $(( $(echo "$last" | sed 's/.*interfaces //') & 1 )) = 1 ] || { echo "  FAIL a satisfied Wi-Fi path once Wi-Fi is back"; fail=1; }
[ $fail = 0 ] && echo "== android-network: OK ==" || { echo "== android-network: FAILED =="; exit 1; }
