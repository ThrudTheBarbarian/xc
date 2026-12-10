#!/bin/bash
# emit-app.sh — --emit-app packages a macOS or iOS app bundle (#1182): the
# layout, the generated Info.plist (read back with plutil), the usage
# descriptions --uses-permission NAME=reason writes, --bundle-id, --plist-merge
# (arrays gain what they lack, dicts merge, other values replace), and the
# refusals. The macOS app runs. Each compiler in XCCS is checked (default: the
# two this tree builds). macOS hosts only: plutil and the SDKs are Apple's.
#
#   bash tests/driver/emit-app.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
[ "$(uname -s)" = Darwin ] || { echo "emit-app: skipped (not macOS)"; exit 0; }
XCCS=${XCCS:-"$ROOT/bin/osx/xcc $ROOT/bin/osx/xcc-xc"}
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cd "$W" || exit 1
cat > hello.xc <<'XC'
#import "Stdio.xc"
i32 main(void)
    {
    Stdio.printf("hello from the app\n");
    return 0;
    }
XC
cat > modes.plist <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>UIBackgroundModes</key>
	<array><string>fetch</string></array>
	<key>BGTaskSchedulerPermittedIdentifiers</key>
	<array><string>org.example.refresh</string></array>
	<key>CFBundleShortVersionString</key>
	<string>2.0</string>
</dict>
</plist>
PL
cat > more.plist <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>UIBackgroundModes</key>
	<array><string>fetch</string><string>processing</string></array>
</dict>
</plist>
PL
cat > notdict.plist <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><array><string>x</string></array></plist>
PL

bad() { echo "FAIL [$X]: $*"; fail=1; }
# key path, expected value: plutil's raw form (a bool is true/false).
want() {
    local got
    got=$(plutil -extract "$2" raw -o - "$1" 2>&1)
    [ "$got" = "$3" ] || bad "$1 $2: got '$got', want '$3'"
}
refused() {   # label, needle, args...
    local label=$1 needle=$2; shift 2
    if "$XCC" "$@" > out.txt 2>&1; then bad "$label: accepted"; return; fi
    grep -q -- "$needle" out.txt || bad "$label: no '$needle' in: $(head -c 200 out.txt)"
}

for XCC in $XCCS; do
    [ -x "$XCC" ] || { echo "emit-app: $XCC is not built"; exit 2; }
    X=$(basename "$XCC")
    rm -rf Hello Hello.app Sim.app Plain.app out.txt
    # ── macOS: layout, identity, permissions, merges ─────────────────────
    "$XCC" -H "$ROOT" -q --emit-app --bundle-id org.example.hello \
        --uses-permission 'CAMERA=Reads the pairing code' --uses-permission INTERNET \
        --uses-permission 'MICROPHONE=Records a voice note' \
        --plist-merge modes.plist --plist-merge more.plist -o Hello hello.xc > out.txt 2>&1 \
        || bad "macOS build: $(head -c 300 out.txt)"
    P=Hello.app/Contents/Info.plist
    [ -x Hello.app/Contents/MacOS/Hello ] || bad "no executable at Hello.app/Contents/MacOS/Hello"
    [ ! -e Hello ] || bad "the bare executable was left beside the bundle"
    [ "$(cat Hello.app/Contents/PkgInfo 2>/dev/null)" = "APPL????" ] || bad "PkgInfo"
    plutil -lint "$P" > /dev/null 2>&1 || bad "plutil -lint $P"
    want "$P" CFBundleExecutable Hello
    want "$P" CFBundleIdentifier org.example.hello
    want "$P" CFBundleName Hello
    want "$P" CFBundlePackageType APPL
    want "$P" CFBundleVersion 1
    want "$P" CFBundleShortVersionString 2.0
    want "$P" NSCameraUsageDescription "Reads the pairing code"
    want "$P" NSCameraUseContinuityCameraDeviceType true
    want "$P" NSMicrophoneUsageDescription "Records a voice note"
    want "$P" UIBackgroundModes.0 fetch
    want "$P" UIBackgroundModes.1 processing
    plutil -extract UIBackgroundModes.2 raw -o - "$P" > /dev/null 2>&1 && bad "UIBackgroundModes repeats fetch"
    want "$P" BGTaskSchedulerPermittedIdentifiers.0 org.example.refresh
    out=$(Hello.app/Contents/MacOS/Hello 2>&1)
    [ "$out" = "hello from the app" ] || bad "the app printed '$out'"
    # The default identifier, and -o Name.app.
    "$XCC" -H "$ROOT" -q --emit-app -o Plain.app hello.xc > out.txt 2>&1 || bad "Plain.app: $(head -c 300 out.txt)"
    want Plain.app/Contents/Info.plist CFBundleIdentifier org.compile_xc.Plain
    want Plain.app/Contents/Info.plist LSMinimumSystemVersion 11.0
    # ── ios-sim: the flat layout and the iOS keys ────────────────────────
    "$XCC" -H "$ROOT" -q -A ios-sim --emit-app --uses-permission 'LOCATION=Shows the nearest stop' \
        -o Sim.app hello.xc > out.txt 2>&1 || bad "ios-sim build: $(head -c 300 out.txt)"
    P=Sim.app/Info.plist
    [ -x Sim.app/Sim ] || bad "no executable at Sim.app/Sim"
    file -b Sim.app/Sim | grep -q "Mach-O 64-bit executable arm64" || bad "Sim.app/Sim is $(file -b Sim.app/Sim)"
    plutil -lint "$P" > /dev/null 2>&1 || bad "plutil -lint $P"
    want "$P" CFBundleExecutable Sim
    want "$P" CFBundleSupportedPlatforms.0 iPhoneSimulator
    want "$P" MinimumOSVersion 15.0
    want "$P" LSRequiresIPhoneOS true
    want "$P" UIDeviceFamily.1 2
    want "$P" NSLocationWhenInUseUsageDescription "Shows the nearest stop"
    plutil -extract UILaunchScreen xml1 -o - "$P" > /dev/null 2>&1 || bad "no UILaunchScreen"
    plutil -extract NSCameraUseContinuityCameraDeviceType raw -o - "$P" > /dev/null 2>&1 \
        && bad "NSCameraUseContinuityCameraDeviceType on iOS"
    # ── refusals ─────────────────────────────────────────────────────────
    refused "a permission with no reason" "needs a reason on macOS and iOS" \
        -H "$ROOT" -q --emit-app --uses-permission CAMERA -o R.app hello.xc
    refused "--emit-app on x86_64" "needs the macOS target" -H "$ROOT" -q -A x86_64 --emit-app -o R hello.xc
    refused "--emit-app with -c" "does not combine with -c" -H "$ROOT" -q --emit-app -c -o R.o hello.xc
    refused "--plist-merge without --emit-app" "needs --emit-app" -H "$ROOT" -q --plist-merge modes.plist -o R hello.xc
    refused "--bundle-id without --emit-app" "needs --emit-app" -H "$ROOT" -q --bundle-id a.b -o R hello.xc
    refused "--uses-permission on a plain executable" "needs -A android --emit-apk or --emit-app" \
        -H "$ROOT" -q --uses-permission 'CAMERA=x' -o R hello.xc
    refused "a fragment that is not a dict" "root is a dict" \
        -H "$ROOT" -q --emit-app --plist-merge notdict.plist -o R.app hello.xc
    refused "--provisioning-profile without --emit-app" "needs --emit-app" \
        -H "$ROOT" -q --provisioning-profile profile.bin -o R hello.xc
    # ── --sign: sealed, and signed over the seal (#1185 adds macOS and a
    # provisioning profile). A self-signed identity: trust is not checked,
    # only that codesign reads the signature and that the seal is the one
    # codesign itself writes for the same bundle (an ad-hoc `codesign -s -` of
    # a copy rewrites _CodeSignature/CodeResources from the bundle's files and
    # the platform's rules; ours must match it byte for byte).
    if [ ! -s self.pem ]; then
        "$XCC" -H "$ROOT" --par-style=cpu -q -O2 -o mkident "$ROOT/selfhost/tools/mkident.xc" \
            -I "$ROOT/selfhost/asm" -I "$ROOT/selfhost/defs" -I "$ROOT/selfhost/link" > out.txt 2>&1 \
            && ./mkident self.pem "emit-app self-signed" > /dev/null 2>&1 || bad "mkident: $(head -c 200 out.txt)"
    fi
    printf 'a stand-in provisioning profile\n' > profile.bin
    for case in "ios-sim:" "ios-sim:prof" "macos:" "macos:prof"; do
        plat=${case%%:*}; withProf=${case#*:}
        rm -rf Signed.app Apple.app
        args=(-H "$ROOT" -q --emit-app --sign self.pem -o Signed.app)
        [ "$plat" = ios-sim ] && args+=(-A ios-sim)
        [ -n "$withProf" ] && args+=(--provisioning-profile profile.bin)
        "$XCC" "${args[@]}" hello.xc > out.txt 2>&1 || { bad "$case --sign: $(head -c 300 out.txt)"; continue; }
        if [ "$plat" = ios-sim ]; then top=Signed.app; pn=embedded.mobileprovision; else top=Signed.app/Contents; pn=embedded.provisionprofile; fi
        cr=$top/_CodeSignature/CodeResources
        [ -s "$cr" ] || { bad "$case: no $cr"; continue; }
        if [ -n "$withProf" ]; then
            cmp -s profile.bin "$top/$pn" || bad "$case: no $top/$pn"
            grep -q "<key>$pn</key>" "$cr" || bad "$case: the seal does not list $pn"
        fi
        codesign -dvvv Signed.app > cs.txt 2>&1 || bad "$case: codesign -dvvv: $(head -c 300 cs.txt)"
        grep -q "^Identifier=org.compile_xc.Signed$" cs.txt || bad "$case: signature identifier: $(grep Identifier cs.txt)"
        grep -q "^Sealed Resources version=2" cs.txt || bad "$case: no sealed resources: $(head -c 300 cs.txt)"
        # Slots -1 (Info.plist) and -3 (the seal) hold their SHA-256: codesign -d
        # prints "Info.plist=not bound" for a signature it cannot validate.
        codesign -d --verbose=6 Signed.app > slots.txt 2>&1
        h1=$(sed -n 's/^ *-1=//p' slots.txt); h3=$(sed -n 's/^ *-3=//p' slots.txt)
        [ -n "$h1" ] && [ "$h1" = "$(shasum -a 256 $top/Info.plist | cut -c1-64)" ] \
            || bad "$case: the signature does not cover Info.plist (slot -1 '$h1')"
        [ -n "$h3" ] && [ "$h3" = "$(shasum -a 256 $cr | cut -c1-64)" ] \
            || bad "$case: the signature does not cover CodeResources (slot -3 '$h3')"
        cp -R Signed.app Apple.app
        codesign -s - --force Apple.app > /dev/null 2>&1 || { bad "$case: codesign could not re-sign a copy"; continue; }
        cmp -s "$cr" "${cr/Signed.app/Apple.app}" || bad "$case: the seal differs from codesign's: $(diff "$cr" "${cr/Signed.app/Apple.app}" | head -6 | tr '\n' ' ')"
        codesign --verify --deep --strict Apple.app > /dev/null 2>&1 || bad "$case: codesign --verify --deep fails on the re-signed copy"
    done
    # ── Android takes the name and drops the reason ──────────────────────
    "$XCC" -H "$ROOT" -q -A android --emit-apk --uses-permission 'CAMERA=Reads the pairing code' \
        -o cam.apk hello.xc > out.txt 2>&1 || bad "android with a reason: $(head -c 300 out.txt)"
    [ "$fail" = 0 ] && echo "emit-app: $X ok"
done
[ "$fail" = 0 ] && echo "emit-app: ok" || echo "emit-app: FAILED"
exit $fail
