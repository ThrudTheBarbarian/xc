#!/bin/bash
# apk-fragment.sh — --manifest-fragment puts a library's elements inside the
# APK manifest's <application> (#1671).
#
# Two fragments: a <provider> with ${package} in its authority and a nested
# <meta-data>, and a <service> with a flags attribute, an integer and a
# relative class name, beside a <meta-data> with an integer value. The
# merged manifest is read back with aapt2 when an Android SDK is installed
# (each value typed as aapt2 types it), else from its string pool. Then each
# refusal: a malformed fragment, an attribute that is not android:, one that
# Android does not have, a resource reference, an element that belongs in
# <manifest>, the activity xcc writes itself, an element declared twice, and
# the option without --emit-apk. A manifest without fragments is unchanged
# (apk-package.sh). Each compiler in XCCS is checked.
#
#   bash tests/driver/apk-fragment.sh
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
cat > files.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<!-- UXKit's file provider -->
<provider xmlns:android="http://schemas.android.com/apk/res/android"
          android:name="org.compile_xc.uxkit.UXFileProvider"
          android:authorities="${package}.uxfiles"
          android:exported="false" android:grantUriPermissions="true">
    <meta-data android:name="org.compile_xc.uxkit.paths" android:value="files &amp; cache"/>
</provider>
XML
cat > sync.xml <<'XML'
<service android:name=".SyncService" android:foregroundServiceType="dataSync|location"
         android:exported='false'/>
<meta-data android:name="org.compile_xc.sync.version" android:value="7"/>
XML
bad() { echo "FAIL [$X]: $*"; fail=1; }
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
refused() {   # label, needle, fragment text
    local label=$1 needle=$2
    printf '%s\n' "$3" > bad.xml
    if "$XCC" -H "$ROOT" -q -A android --emit-apk --bundle-id net.example.app --manifest-fragment bad.xml \
        -o r.apk app.xc > out.txt 2>&1; then bad "$label: accepted"; return; fi
    grep -q -- "$needle" out.txt || bad "$label: no '$needle' in: $(head -c 300 out.txt)"
}

for XCC in $XCCS; do
    [ -x "$XCC" ] || { echo "apk-fragment: $XCC is not built"; exit 2; }
    X=$(basename "$XCC")
    rm -f *.apk
    "$XCC" -H "$ROOT" -q -A android --emit-apk --bundle-id net.example.app \
        --manifest-fragment files.xml --manifest-fragment sync.xml -o app.apk app.xc > out.txt 2>&1 \
        || bad "build: $(head -c 300 out.txt)"
    m=$(manifest_text app.apk)
    for s in org.compile_xc.uxkit.UXFileProvider net.example.app.uxfiles net.example.app.SyncService \
             org.compile_xc.uxkit.paths "files & cache" org.compile_xc.sync.version android.app.NativeActivity; do
        echo "$m" | grep -qF "$s" || bad "'$s' is not in the manifest"
    done
    if [ -n "$AAPT2" ] && [ -x "$AAPT2" ]; then
        # Inside <application>, after the activity: the provider at the
        # application's depth, its meta-data one deeper.
        app=$(echo "$m" | grep -n 'E: application' | cut -d: -f1)
        prov=$(echo "$m" | grep -n 'E: provider' | cut -d: -f1)
        [ -n "$app" ] && [ -n "$prov" ] && [ "$prov" -gt "$app" ] || bad "aapt2: no provider inside application"
        ai=$(echo "$m" | grep 'E: application' | sed 's/E:.*//' | wc -c)
        pi=$(echo "$m" | grep 'E: provider' | sed 's/E:.*//' | wc -c)
        [ "$pi" -eq $((ai + 4)) ] || bad "aapt2: the provider is not a child of application"
        echo "$m" | grep -q 'android:authorities(0x01010018)="net.example.app.uxfiles"' \
            || bad "aapt2: authorities: $(echo "$m" | grep -m1 authorities)"
        echo "$m" | grep -q 'grantUriPermissions(0x0101001b)=true$' \
            || bad "aapt2: grantUriPermissions: $(echo "$m" | grep -m1 grantUriPermissions)"
        echo "$m" | grep -A3 'E: provider' | grep -q 'exported(0x01010010)=false$' \
            || bad "aapt2: provider exported: $(echo "$m" | grep -A3 'E: provider' | grep exported)"
        echo "$m" | grep -q 'foregroundServiceType(0x01010599)=0x00000009$' \
            || bad "aapt2: foregroundServiceType: $(echo "$m" | grep -m1 foregroundServiceType)"
        echo "$m" | grep -A1 'org.compile_xc.sync.version' | grep -q 'value(0x01010024)=7$' \
            || bad "aapt2: meta-data integer value: $(echo "$m" | grep -A1 sync.version | tail -1)"
    fi
    refused "an unclosed element" "bad.xml:2: <service> is not closed" '<service android:name="a.B">'
    refused "mismatched tags" "bad.xml:2: </receiver> closes <service>" '<service android:name="a.B">
</receiver>'
    refused "text in an element" "text in <service>" '<service android:name="a.B">hello</service>'
    refused "a bare ampersand" "a bare '&'" '<service android:name="a&B"/>'
    refused "an attribute that is not android:" "'tools:node' on <service>" '<service tools:node="merge" android:name="a.B"/>'
    refused "an unknown attribute" "android:frobnicate is not an Android framework attribute" '<service android:name="a.B" android:frobnicate="1"/>'
    refused "a boolean given a word" "android:exported takes boolean" '<service android:name="a.B" android:exported="maybe"/>'
    refused "a resource reference" "names a resource" '<service android:name="a.B" android:label="@string/x"/>'
    refused "an element of <manifest>" "<uses-permission> belongs in <manifest>" '<uses-permission android:name="android.permission.CAMERA"/>'
    refused "the activity xcc writes" "is written by xcc itself" '<activity android:name="android.app.NativeActivity"/>'
    refused "an element twice" "is declared twice" '<service android:name="a.B"/>
<service android:name="a.B"/>'
    refused "an empty fragment" "bad.xml:1: no elements" '<!-- nothing -->'
    if "$XCC" -H "$ROOT" -q --manifest-fragment files.xml -o r app.xc > out.txt 2>&1; then
        bad "--manifest-fragment without --emit-apk: accepted"
    else
        grep -q "need -A android --emit-apk" out.txt || bad "--manifest-fragment without --emit-apk: $(head -c 200 out.txt)"
    fi
    [ "$fail" = 0 ] && echo "apk-fragment: $X ok"
done
# The two compilers write the same manifest.
set -- $XCCS
if [ $# -ge 2 ]; then
    # The same output name for each: the label is the APK's name.
    for c in "$@"; do
        mkdir -p "d-$(basename "$c")"
        "$c" -H "$ROOT" -q -A android --emit-apk --bundle-id net.example.app \
            --manifest-fragment files.xml --manifest-fragment sync.xml -o "d-$(basename "$c")/same.apk" app.xc > /dev/null 2>&1
        unzip -p "d-$(basename "$c")/same.apk" AndroidManifest.xml > "m-$(basename "$c").bin"
    done
    cmp -s "m-$(basename "$1").bin" "m-$(basename "$2").bin" || { echo "FAIL: the manifests differ between $(basename "$1") and $(basename "$2")"; fail=1; }
fi
[ -n "$AAPT2" ] || echo "note: no aapt2, the manifest was read from its string pool"
[ "$fail" = 0 ] && echo "apk-fragment: ok" || echo "apk-fragment: FAILED"
exit $fail
