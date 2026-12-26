#!/bin/bash
# emit-app.sh — --emit-app packages a macOS or iOS app bundle (#1182): the
# layout, the generated Info.plist (read back with plutil), the usage
# descriptions --uses-permission NAME=reason writes, --bundle-id, --plist-merge
# (arrays gain what they lack, dicts merge, other values replace), and the
# refusals. The macOS app runs. Each compiler in XCCS is checked (default: the
# two this tree builds). macOS hosts only: plutil and the SDKs are Apple's.
# --app-service and --app-daemon (#1792) put a worker and its launchd plist
# in the app, which is then sealed (ad hoc without --sign) with the worker as
# nested code: the seal is the one codesign writes, the app passes codesign
# --verify --deep --strict, and every xcc in $XCCS builds the same app.
# The libraries xcc's own install provides go in Contents/Frameworks (#1919),
# and the app runs with that install gone.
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
    # the platform's rules; ours must match it byte for byte). Built without
    # libRuntime: codesign will not sign over nested code signed with a
    # self-signed identity, which has no code-signing key usage. The services
    # case below compares a seal with nested code.
    if [ ! -s self.pem ]; then
        "$XCC" -H "$ROOT" --par-style=cpu -q -O2 -o mkident "$ROOT/selfhost/tools/mkident.xc" \
            -I "$ROOT/selfhost/asm" -I "$ROOT/selfhost/defs" -I "$ROOT/selfhost/link" > out.txt 2>&1 \
            && ./mkident self.pem "emit-app self-signed" > /dev/null 2>&1 || bad "mkident: $(head -c 200 out.txt)"
    fi
    printf 'a stand-in provisioning profile\n' > profile.bin
    for case in "ios-sim:" "ios-sim:prof" "macos:" "macos:prof"; do
        plat=${case%%:*}; withProf=${case#*:}
        rm -rf Signed.app Apple.app
        args=(-H "$ROOT" -q --no-runtime-lib --emit-app --sign self.pem -o Signed.app)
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
    # ── --app-service / --app-daemon (#1792) ─────────────────────────────
    rm -rf Svc.app SvcS.app SApple.app helper Dup Dup.app
    "$XCC" -H "$ROOT" -q -o helper hello.xc > out.txt 2>&1 || bad "helper: $(head -c 200 out.txt)"
    "$XCC" -H "$ROOT" -q --emit-app --bundle-id org.example.svc --app-service org.example.svc.worker=helper \
        --app-daemon org.example.svc.daemon=helper -o Svc.app hello.xc > out.txt 2>&1 \
        || bad "services build: $(head -c 300 out.txt)"
    [ -x Svc.app/Contents/MacOS/helper ] || bad "no worker at Svc.app/Contents/MacOS/helper"
    for sp in LaunchAgents/org.example.svc.worker LaunchDaemons/org.example.svc.daemon; do
        P=Svc.app/Contents/Library/$sp.plist
        plutil -lint "$P" > /dev/null 2>&1 || { bad "plutil -lint $P"; continue; }
        want "$P" Label "${sp#*/}"
        want "$P" BundleProgram Contents/MacOS/helper
        want "$P" AssociatedBundleIdentifiers.0 org.example.svc
        plutil -extract MachServices xml1 -o - "$P" 2>/dev/null | grep -q "<key>${sp#*/}</key>" \
            || bad "$P: MachServices does not name ${sp#*/}"
    done
    codesign --verify --deep --strict Svc.app > cs.txt 2>&1 || bad "services: codesign --verify --deep --strict: $(head -c 300 cs.txt)"
    codesign -dvvv Svc.app 2>&1 | grep -q "^Identifier=org.example.svc$" || bad "services: the app is not signed as org.example.svc"
    cp -R Svc.app SApple.app
    codesign -s - --force SApple.app > /dev/null 2>&1 || bad "services: codesign could not re-sign a copy"
    cmp -s Svc.app/Contents/_CodeSignature/CodeResources SApple.app/Contents/_CodeSignature/CodeResources \
        || bad "services: the seal differs from codesign's: $(diff Svc.app/Contents/_CodeSignature/CodeResources SApple.app/Contents/_CodeSignature/CodeResources | head -6 | tr '\n' ' ')"
    rm -rf "svc-$X.app"; cp -R Svc.app "svc-$X.app"
    # With --sign the worker is signed with the identity before it is sealed.
    "$XCC" -H "$ROOT" -q --emit-app --sign self.pem --app-service org.example.svc.worker=helper \
        -o SvcS.app hello.xc > out.txt 2>&1 || bad "services --sign: $(head -c 300 out.txt)"
    codesign -dvvv SvcS.app/Contents/MacOS/helper > cs.txt 2>&1
    # A self-signed identity is not trusted, so codesign names no authority:
    # the CMS signature (where ad hoc has none) and no ad-hoc flag show it.
    grep -q "^Identifier=helper$" cs.txt && grep -q "^Signature size=" cs.txt && ! grep -q "adhoc" cs.txt \
        || bad "services --sign: the worker is not signed with the identity: $(head -c 300 cs.txt)"
    grep -q "<key>MacOS/helper</key>" SvcS.app/Contents/_CodeSignature/CodeResources || bad "services --sign: the seal does not list the worker"
    # …and so is the libRuntime the bundle carries (#1919).
    codesign -dvvv SvcS.app/Contents/Frameworks/libRuntime.dylib > cs.txt 2>&1
    grep -q "^Identifier=libRuntime$" cs.txt && grep -q "^Signature size=" cs.txt && ! grep -q "adhoc" cs.txt \
        || bad "services --sign: Frameworks/libRuntime.dylib is not signed with the identity: $(head -c 300 cs.txt)"
    grep -q "<key>Frameworks/libRuntime.dylib</key>" SvcS.app/Contents/_CodeSignature/CodeResources \
        || bad "services --sign: the seal does not list Frameworks/libRuntime.dylib"
    printf 'not an executable\n' > notexe
    cp helper Dup
    refused "--app-service without --emit-app" "need --emit-app for macOS" -H "$ROOT" -q --app-service a.b=helper -o R hello.xc
    rm -rf R.app
    refused "--app-service for iOS" "need --emit-app for macOS" -H "$ROOT" -q -A ios-sim --emit-app --app-service a.b=helper -o R.app hello.xc
    refused "--app-service with no worker" "takes <name>=<worker>" -H "$ROOT" -q --emit-app --app-service a.b -o R.app hello.xc
    refused "--app-service with a bad name" "takes <name>=<worker>" -H "$ROOT" -q --emit-app --app-service 'a b=helper' -o R.app hello.xc
    refused "a service named twice" "is named twice" -H "$ROOT" -q --emit-app --app-service a.b=helper --app-daemon a.b=helper -o R.app hello.xc
    rm -rf Dup.app
    refused "a worker with the app's name" "has the app's own executable's name" -H "$ROOT" -q --emit-app --app-service a.b=Dup -o Dup.app hello.xc
    refused "a worker that is not an executable" "is not a signed Mach-O executable" -H "$ROOT" -q --emit-app --app-service a.b=notexe -o R.app hello.xc
    [ -d R.app ] || [ -d Dup.app ] && bad "a refused --app-service or --app-daemon left a bundle behind"
    # ── a rebuild replaces the bundle whole (#1884) ──────────────────────
    rm -rf Re.app
    "$XCC" -H "$ROOT" -q --emit-app -o Re.app hello.xc > out.txt 2>&1 || bad "first build of Re.app: $(head -c 200 out.txt)"
    printf 'stale\n' > Re.app/Contents/stale.txt
    "$XCC" -H "$ROOT" -q --emit-app --app-service org.example.re=helper -o Re.app hello.xc > out.txt 2>&1 \
        || bad "a rebuild into an existing Re.app: $(head -c 200 out.txt)"
    [ -e Re.app/Contents/stale.txt ] && bad "the rebuild kept a file of the old Re.app"
    [ -f Re.app/Contents/Library/LaunchAgents/org.example.re.plist ] || bad "the rebuilt Re.app has no service plist"
    codesign --verify --deep --strict Re.app > cs.txt 2>&1 || bad "the rebuilt Re.app: $(head -c 200 cs.txt)"
    before=$(shasum -a 256 Re.app/Contents/MacOS/Re Re.app/Contents/_CodeSignature/CodeResources)
    refused "a refused rebuild" "is not a signed Mach-O executable" -H "$ROOT" -q --emit-app --app-service a.b=notexe -o Re.app hello.xc
    [ "$(shasum -a 256 Re.app/Contents/MacOS/Re Re.app/Contents/_CodeSignature/CodeResources 2>&1)" = "$before" ] \
        || bad "a refused rebuild changed the existing Re.app"
    left=$(ls -d ./*.xcc-* 2>/dev/null)
    [ -z "$left" ] || bad "a build left its staging bundle behind: $left"
    rm -rf Re.app
    # ── xcc's own libraries travel in the bundle (#1919) ────────────────
    # Built against a copy of this tree's support directory, which is gone
    # when the app runs: libRuntime comes from the bundle's Frameworks/, the
    # app and its worker load it from there, and no run path names a
    # directory of the machine that built them.
    rm -rf Port.app home phelper
    mkdir home && for e in "$ROOT"/*; do [ "$(basename "$e")" = support ] || ln -s "$e" home/; done
    cp -R "$ROOT/support" home/support
    mkdir -p home/support/crypto && cp -R "$ROOT/../frameworks/crypto/lib" home/support/crypto/lib
    "$XCC" -H "$W/home" -q -o phelper hello.xc > out.txt 2>&1 || bad "own libraries: worker: $(head -c 200 out.txt)"
    "$XCC" -H "$W/home" -q --emit-app --bundle-id org.example.port --app-service org.example.port.worker=phelper \
        -o Port.app hello.xc > out.txt 2>&1 || bad "own libraries: build: $(head -c 300 out.txt)"
    [ -f Port.app/Contents/Frameworks/libRuntime.dylib ] || bad "own libraries: no Contents/Frameworks/libRuntime.dylib"
    for img in MacOS/Port MacOS/phelper Frameworks/libRuntime.dylib; do
        rp=$(otool -l "Port.app/Contents/$img" 2>/dev/null | sed -n '/cmd LC_RPATH/,/path /s/^ *path \([^ ]*\).*/\1/p' | tr '\n' ' ')
        case " $rp" in *" /"*) bad "own libraries: $img keeps an absolute run path: $rp";; esac
    done
    otool -l Port.app/Contents/MacOS/Port | grep -q "path @loader_path/../Frameworks " || bad "own libraries: the app has no run path to Frameworks/"
    grep -q "<key>Frameworks/libRuntime.dylib</key>" Port.app/Contents/_CodeSignature/CodeResources \
        || bad "own libraries: the seal does not list Frameworks/libRuntime.dylib"
    codesign --verify --deep --strict Port.app > cs.txt 2>&1 || bad "own libraries: codesign --verify --deep --strict: $(head -c 300 cs.txt)"
    rm -rf home
    out=$(Port.app/Contents/MacOS/Port 2>&1)
    [ "$out" = "hello from the app" ] || bad "own libraries: with xcc's home gone the app printed '$out'"
    out=$(Port.app/Contents/MacOS/phelper 2>&1)
    [ "$out" = "hello from the app" ] || bad "own libraries: with xcc's home gone the worker printed '$out'"
    rm -rf "port-$X.app"; cp -R Port.app "port-$X.app"
    # ── Android takes the name and drops the reason ──────────────────────
    "$XCC" -H "$ROOT" -q -A android --emit-apk --uses-permission 'CAMERA=Reads the pairing code' \
        -o cam.apk hello.xc > out.txt 2>&1 || bad "android with a reason: $(head -c 300 out.txt)"
    [ "$fail" = 0 ] && echo "emit-app: $X ok"
done
# The same app from each compiler (#1792, #1919).
for kind in svc port; do
    set -- $kind-*.app
    if [ $# -ge 2 ]; then
        diff -r "$1" "$2" > d.txt 2>&1 || { echo "FAIL: $1 and $2 differ: $(head -c 300 d.txt)"; fail=1; }
    fi
done
[ "$fail" = 0 ] && echo "emit-app: ok" || echo "emit-app: FAILED"
exit $fail
