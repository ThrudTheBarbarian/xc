#!/bin/bash
# apk-package.sh — an APK's package and manifest attributes (#1216):
# --bundle-id names the package (default org.compile_xc.<name>), checked as a
# Java package name; the app's library is always named in <application> as
# org.compile_xc.app_lib, beside android.app.lib_name (what NativeActivity
# loads first, a shim with --lib-name) (#1229); and --manifest-attr takes android:<name>=<value> as
# Android's documentation writes it, while an attribute name xcc does not know
# is still refused. The manifest is read back with aapt2 when an Android SDK
# is installed, else from its string pool. Each compiler in XCCS is checked.
#
#   bash tests/driver/apk-package.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XCCS=${XCCS:-"$ROOT/bin/$XC_PLAT/xcc $ROOT/bin/$XC_PLAT/xcc-xc"}
AAPT2=${AAPT2:-$(ls -d "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/*/aapt2 2>/dev/null | tail -1)}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cd "$W" || exit 1
printf 'i32 main(void) { return 0; }\n' > app.xc
bad() { echo "FAIL [$X]: $*"; fail=1; }

# The manifest as text: aapt2's xmltree, or (no SDK) the UTF-16 strings of
# the binary XML's string pool, one per line.
manifest_text() {
    if [ -n "$AAPT2" ] && [ -x "$AAPT2" ]; then
        "$AAPT2" dump xmltree --file AndroidManifest.xml "$1" 2>&1
    else
        unzip -p "$1" AndroidManifest.xml | python3 -c '
import re, sys
d = sys.stdin.buffer.read()
for m in re.finditer(rb"(?:[\x20-\x7e]\x00){3,}", d):
    print(m.group(0).decode("utf-16-le"))'
    fi
}
refused() {   # label, needle, args...
    local label=$1 needle=$2; shift 2
    if "$XCC" "$@" > out.txt 2>&1; then bad "$label: accepted"; return; fi
    grep -q -- "$needle" out.txt || bad "$label: no '$needle' in: $(head -c 200 out.txt)"
}

for XCC in $XCCS; do
    [ -x "$XCC" ] || { echo "apk-package: $XCC is not built"; exit 2; }
    X=$(basename "$XCC")
    rm -f *.apk
    "$XCC" -H "$ROOT" -q -A android --emit-apk --bundle-id net.example.app \
        --manifest-attr android:debuggable=true -o app.apk app.xc > out.txt 2>&1 || bad "build: $(head -c 300 out.txt)"
    m=$(manifest_text app.apk)
    echo "$m" | grep -q "net.example.app" || bad "the package is not net.example.app: $(echo "$m" | head -5)"
    echo "$m" | grep -q "debuggable" || bad "android:debuggable is not in the manifest"
    if [ -n "$AAPT2" ] && [ -x "$AAPT2" ]; then
        echo "$m" | grep -q 'package="net.example.app"' || bad "aapt2: package: $(echo "$m" | grep -m1 package)"
        echo "$m" | grep -q 'android:debuggable.*=true\|android:debuggable(0x0101000f)=(type 0x12)0xffffffff' \
            || bad "aapt2: debuggable: $(echo "$m" | grep -m1 debuggable)"
        # The activity keeps running through a rotation, a resize, a keyboard
        # and a dark-mode switch (#1264): orientation|screenSize|screenLayout|
        # smallestScreenSize|keyboardHidden|uiMode.
        echo "$m" | grep -qi 'android:configChanges(0x0101001f)=\(([^)]*)\)\?0x0*fa0' \
            || bad "aapt2: activity configChanges: $(echo "$m" | grep -m1 configChanges)"
    fi
    echo "$m" | grep -q "configChanges" || bad "android:configChanges is not in the manifest"
    # With a package of its own and a shim loaded first: both keys (#1229).
    "$XCC" -H "$ROOT" -q -A android --emit-apk --bundle-id net.example.app --lib-name UXAndroid \
        -o shim.apk app.xc > out.txt 2>&1 || bad "shim build: $(head -c 300 out.txt)"
    m=$(manifest_text shim.apk)
    echo "$m" | grep -q "org.compile_xc.app_lib" || bad "no org.compile_xc.app_lib meta-data"
    echo "$m" | grep -q "UXAndroid" || bad "android.app.lib_name no longer names the --lib-name shim"
    if [ -n "$AAPT2" ] && [ -x "$AAPT2" ]; then
        # The app's own library, lib<name>.so in the APK: its name comes from
        # the output's (-o shim.apk: libshim.so), not the source's.
        al=$(unzip -l shim.apk | sed -n 's#.*lib/arm64-v8a/lib\(.*\)\.so$#\1#p' | grep -vx UXAndroid | head -1)
        echo "$m" | grep -A1 '"org.compile_xc.app_lib"' | grep -q "android:value.*=\"$al\"" \
            || bad "aapt2: org.compile_xc.app_lib is not \"$al\", the APK's lib$al.so: $(echo "$m" | grep -A1 app_lib | tail -1)"
        echo "$m" | grep -A1 '"android.app.lib_name"' | grep -q 'android:value.*="UXAndroid"' \
            || bad "aapt2: android.app.lib_name is not \"UXAndroid\": $(echo "$m" | grep -A1 lib_name | tail -1)"
    fi
    "$XCC" -H "$ROOT" -q -A android --emit-apk -o plain.apk app.xc > out.txt 2>&1 || bad "plain build: $(head -c 300 out.txt)"
    manifest_text plain.apk | grep -q "org.compile_xc.plain" || bad "the default package is not org.compile_xc.plain"
    refused "a package name with one part" "is not an Android package name" \
        -H "$ROOT" -q -A android --emit-apk --bundle-id app -o r.apk app.xc
    refused "a package part starting with a digit" "is not an Android package name" \
        -H "$ROOT" -q -A android --emit-apk --bundle-id net.9lives -o r.apk app.xc
    refused "--bundle-id on a plain executable" "needs --emit-app or -A android --emit-apk" \
        -H "$ROOT" -q --bundle-id net.example.app -o r app.xc
    refused "an attribute xcc does not know" "has no attribute 'theme'" \
        -H "$ROOT" -q -A android --emit-apk --manifest-attr android:theme=x -o r.apk app.xc
    [ "$fail" = 0 ] && echo "apk-package: $X ok"
done
[ -n "$AAPT2" ] || echo "note: no aapt2, the manifest was read from its string pool"
[ "$fail" = 0 ] && echo "apk-package: ok" || echo "apk-package: FAILED"
exit $fail
