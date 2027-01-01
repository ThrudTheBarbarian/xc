#!/bin/bash
# ios.sh — IPC in an iOS app extension (#1792): a worker packaged into the
# app's PlugIns with --app-extension, serving over a Unix socket in the app
# group container, each side identified from the other's audit token.
#
#   P   packaging (macOS only, no simulator): the appex layout and Info.plist
#       keys, the appex and app seals compared with codesign's own, the
#       identifiers and entitlements, the refusals
#   S   in the booted simulator (skipped cleanly without xcrun or one):
#       calls, SharedBuffers plain and secret, forwarding a received buffer,
#       the size limit, the worker crashing and a restarted worker, a client
#       gone, requirement kinds, a worker that refuses unmarked clients, a
#       worker that refuses everyone, status, install, the same-user mode
#       under XC_IPC_DIR, and exitWhenIdle
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ -x "$XC" ] || { echo "== ipc-ios: FAILED: $XC is not built =="; exit 1; }
if [ "$(uname -s)" != Darwin ]; then
    echo "== ipc-ios: SKIPPED (macOS only) =="
    exit 0
fi
XCCS=${XCCS:-"$ROOT/bin/osx/xcc $ROOT/bin/osx/xcc-xc"}
SVCN=org.compile_xc.ipctest
GROUP=group.org.compile-xc.ipc-ios-test
work=$(mktemp -d "${TMPDIR:-/tmp}/xc-ipc-ios.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { echo "FAIL [$1]: $2"; fail=1; }
ok() { echo "ok   $1"; }

cp tests/ipc/ios_calc.xc "$work/ios_calc.xc" || exit 1
cp tests/ipc/ios_worker.xc "$work/worker.xc" || exit 1
cp tests/ipc/ios_client.xc "$work/client.xc" || exit 1
cd "$work" || exit 1

cat > ent.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.application-groups</key>
	<array><string>$GROUP</string></array>
</dict>
</plist>
PL

want() { # plist, key path, expected value
    local got
    got=$(plutil -extract "$2" raw -o - "$1" 2>&1)
    [ "$got" = "$3" ] || bad "$4" "$1 $2: got '$got', want '$3'"
}
refused() { # label, needle, compiler, args...
    local label=$1 needle=$2 X=$3; shift 3
    if "$X" "$@" > r.txt 2>&1; then bad "$label" "accepted"; return; fi
    grep -q -- "$needle" r.txt || bad "$label" "no '$needle' in: $(head -c 200 r.txt)"
}

# ── P: packaging ────────────────────────────────────────────────────────────
for XCC in $XCCS; do
    [ -x "$XCC" ] || { bad "P" "$XCC is not built"; continue; }
    X=$(basename "$XCC")
    rm -rf App.app App Adhoc.app Adhoc AdhocI.app AdhocO.app out.txt self.pem mkident worker
    if [ ! -s self.pem ]; then
        "$XCC" -H "$ROOT" --par-style=cpu -q -O2 -o mkident "$ROOT/selfhost/tools/mkident.xc" \
            -I "$ROOT/selfhost/asm" -I "$ROOT/selfhost/defs" -I "$ROOT/selfhost/link" > out.txt 2>&1 \
            && ./mkident self.pem "ipc-ios self-signed" > /dev/null 2>&1 \
            || { bad "P $X" "mkident: $(head -c 200 out.txt)"; continue; }
    fi
    "$XCC" -H "$ROOT" -q -A ios-sim -o worker worker.xc > out.txt 2>&1 \
        || { bad "P $X" "worker build: $(head -c 300 out.txt)"; continue; }

    # The signed app with its extension.
    "$XCC" -H "$ROOT" -q -A ios-sim --emit-app --bundle-id org.compile_xc.ipcapp \
        --app-extension "$SVCN=worker" --sign self.pem --sign-entitlements ent.plist \
        -o App client.xc > out.txt 2>&1 \
        || { bad "P $X" "App build: $(head -c 300 out.txt)"; continue; }
    A=App.app/PlugIns/worker.appex
    [ -x App.app/App ] || bad "P $X" "no App.app/App"
    [ -x $A/worker ] || bad "P $X" "no $A/worker"
    [ -f $A/Info.plist ] || bad "P $X" "no $A/Info.plist"
    [ -f $A/_CodeSignature/CodeResources ] || bad "P $X" "no $A/_CodeSignature/CodeResources"
    plutil -lint $A/Info.plist > /dev/null 2>&1 || bad "P $X" "plutil -lint appex Info.plist"
    want $A/Info.plist CFBundleExecutable worker "P $X"
    want $A/Info.plist CFBundleIdentifier org.compile_xc.ipcapp.worker "P $X"
    want $A/Info.plist CFBundleName worker "P $X"
    want $A/Info.plist CFBundlePackageType 'XPC!' "P $X"
    want $A/Info.plist CFBundleShortVersionString 1.0 "P $X"
    want $A/Info.plist CFBundleVersion 1 "P $X"
    want $A/Info.plist CFBundleSupportedPlatforms.0 iPhoneSimulator "P $X"
    want $A/Info.plist MinimumOSVersion 15.0 "P $X"
    want $A/Info.plist NSExtension.NSExtensionPointIdentifier com.apple.ui-services "P $X"
    want $A/Info.plist XCIPCServiceName "$SVCN" "P $X"
    want App.app/Info.plist CFBundleIdentifier org.compile_xc.ipcapp "P $X"
    want App.app/Info.plist CFBundleExecutable App "P $X"
    codesign -dvvv $A/worker > cs.txt 2>&1
    grep -q "^Identifier=org.compile_xc.ipcapp.worker$" cs.txt || bad "P $X" "appex identifier: $(head -c 200 cs.txt)"
    codesign -dvvv App.app/App > cs.txt 2>&1
    grep -q "^Identifier=org.compile_xc.ipcapp$" cs.txt || bad "P $X" "app identifier: $(head -c 200 cs.txt)"
    # No codesign --verify on the self-signed build: mkident's certificate has
    # no code-signing key usage, which codesign's policy rejects (emit-app.sh
    # says the same of its signed cases); the seals are checked below.
    codesign -d --entitlements - $A/worker > ent.out 2>&1
    grep -q "$GROUP" ent.out || bad "P $X" "appex entitlements: $(head -c 200 ent.out)"
    codesign -d --entitlements - App.app/App > ent.out 2>&1
    grep -q "$GROUP" ent.out || bad "P $X" "app entitlements: $(head -c 200 ent.out)"

    # Ad hoc: the seals are the ones codesign writes for the same files.
    "$XCC" -H "$ROOT" -q -A ios-sim --emit-app --bundle-id org.compile_xc.ipcad \
        --app-extension "$SVCN=worker" -o Adhoc client.xc > out.txt 2>&1 \
        || { bad "P $X" "Adhoc build: $(head -c 300 out.txt)"; continue; }
    codesign --verify --deep --strict Adhoc.app > cs.txt 2>&1 \
        || bad "P $X" "ad hoc: codesign --verify --deep --strict: $(head -c 200 cs.txt)"
    # Each seal against codesign's own: the appex is re-signed in one copy
    # (which rewrites the appex executable, so the outer seal is checked in
    # another copy, where only the app is re-signed).
    cp -R Adhoc.app AdhocI.app
    codesign -s - --force AdhocI.app/PlugIns/worker.appex > cs.txt 2>&1 \
        || bad "P $X" "codesign could not re-sign the appex: $(head -c 200 cs.txt)"
    cmp -s Adhoc.app/PlugIns/worker.appex/_CodeSignature/CodeResources \
           AdhocI.app/PlugIns/worker.appex/_CodeSignature/CodeResources \
        || bad "P $X" "the appex seal differs from codesign's: $(diff Adhoc.app/PlugIns/worker.appex/_CodeSignature/CodeResources AdhocI.app/PlugIns/worker.appex/_CodeSignature/CodeResources | head -6 | tr '\n' ' ')"
    cmp -s Adhoc.app/PlugIns/worker.appex/Info.plist AdhocI.app/PlugIns/worker.appex/Info.plist \
        || bad "P $X" "the appex Info.plist differs from codesign's copy"
    cp -R Adhoc.app AdhocO.app
    codesign -s - --force AdhocO.app > cs.txt 2>&1 \
        || bad "P $X" "codesign could not re-sign the app: $(head -c 200 cs.txt)"
    cmp -s Adhoc.app/_CodeSignature/CodeResources AdhocO.app/_CodeSignature/CodeResources \
        || bad "P $X" "the app seal differs from codesign's: $(diff Adhoc.app/_CodeSignature/CodeResources AdhocO.app/_CodeSignature/CodeResources | head -6 | tr '\n' ' ')"
    codesign --verify --deep --strict AdhocO.app > cs.txt 2>&1 \
        || bad "P $X" "re-signed app: codesign --verify --deep --strict: $(head -c 200 cs.txt)"

    # Refusals.
    refused "P $X --app-extension without --emit-app" "needs --emit-app for -A ios or -A ios-sim" "$XCC" \
        -H "$ROOT" -q -A ios-sim --app-extension org.example.e=worker -o R client.xc
    refused "P $X --app-extension on a macOS app" "needs --emit-app for -A ios or -A ios-sim" "$XCC" \
        -H "$ROOT" -q --emit-app --app-extension org.example.e=worker -o R client.xc
    refused "P $X --app-extension worker not built" "cannot read 'nosuch'" "$XCC" \
        -H "$ROOT" -q -A ios-sim --emit-app --app-extension org.example.e=nosuch -o R client.xc
    refused "P $X --app-extension bad name" "takes <name>=<worker>" "$XCC" \
        -H "$ROOT" -q -A ios-sim --emit-app --app-extension 'a b=worker' -o R client.xc
    refused "P $X --app-extension named twice" "is named twice" "$XCC" \
        -H "$ROOT" -q -A ios-sim --emit-app --app-extension org.example.e=worker --app-extension org.example.e=worker -o R client.xc
    refused "P $X --app-extension the app's own name" "has the app's own executable's name" "$XCC" \
        -H "$ROOT" -q -A ios-sim --emit-app --app-extension org.example.e=worker -o worker client.xc
    cp worker 'bad name'
    refused "P $X --app-extension bad worker name" "has a name an app extension cannot take" "$XCC" \
        -H "$ROOT" -q -A ios-sim --emit-app --app-extension "org.example.e=bad name" -o R client.xc
    ok "P $X: packaging, seals, refusals"
done

# ── S: the simulator ────────────────────────────────────────────────────────
if ! command -v xcrun > /dev/null 2>&1; then
    echo "== ipc-ios: SKIPPED simulator (no xcrun) =="
    exit $fail
fi
UDID=$(xcrun simctl list devices 2>/dev/null | grep -m1 'iPhone.*(Booted)' | grep -oE '[0-9A-F-]{36}')
if [ -z "$UDID" ]; then
    echo "== ipc-ios: SKIPPED simulator (no booted iPhone simulator) =="
    exit $fail
fi

# What the runs need: the app (built above by the last compiler in XCCS),
# the standalone worker and client for the same-user mode, and a second app
# signed under its own identifier, which the marker worker requires.
rm -rf App.app App Marker.app Marker worker plainclient
sok=1
sbuild() { # label, compiler args...
    local label=$1; shift
    "$XC" -H "$ROOT" -q -A ios-sim "$@" > b.txt 2>&1 || { bad "S build" "$label: $(head -c 300 b.txt)"; sok=0; }
}
sbuild worker -o worker worker.xc
sbuild plainclient -o plainclient client.xc
sbuild App --emit-app --bundle-id org.compile_xc.ipcapp \
    --app-extension "$SVCN=worker" --sign self.pem --sign-entitlements ent.plist \
    -o App client.xc
cp client.xc marker.xc
sbuild Marker --emit-app --bundle-id org.compile_xc.ipcmarker \
    --app-extension "$SVCN=worker" --sign self.pem --sign-entitlements ent.plist \
    -o Marker marker.xc
[ $sok = 1 ] || { echo "== ipc-ios: FAILED building the simulator fixtures =="; exit 1; }

APP="$work/App.app"
AEXE="$APP/App"
WEXE="$APP/PlugIns/worker.appex/worker"
MEXE="$work/Marker.app/Marker"
PLAIN="$work/plainclient"
WPLAIN="$work/worker"
sim() { xcrun simctl spawn "$UDID" "$@"; }

OUT=""
run() { OUT=$("$@" 2>&1); }
want_exact() { # label, expected whole output
    if [ "$OUT" = "$2" ]; then ok "$1"; else
        bad "$1" "output differs:
$(printf '%s\n' "$OUT" | sed 's/^/    got:  /')
$(printf '%s\n' "$2" | sed 's/^/    want: /')"
    fi
}
want_line() { # label, extended regex: at least one line matches
    if printf '%s\n' "$OUT" | grep -qE -- "$2"; then ok "$1"; else
        bad "$1" "no line matches /$2/ in:
$(printf '%s\n' "$OUT" | sed 's/^/    got:  /')"
    fi
}
want_log() { # label, log file, extended regex
    if grep -qE -- "$3" "$2"; then ok "$1"; else
        bad "$1" "no line matches /$3/ in $2:
$(head -c 400 "$2" | sed 's/^/    got:  /')"
    fi
}

GDIR=""
run sim "$AEXE" dir
if printf '%s\n' "$OUT" | grep -q '^dir /'; then
    GDIR=${OUT#dir }
    ok "S dir: app group socket directory"
else
    bad "S dir" "no socket directory: $OUT"
fi
GSOCK="$GDIR/$SVCN.sock"

WPID=""
start_w() { # log, binary, args...: a previous worker has exited; its socket file is stale
    local log=$1 bin=$2; shift 2
    rm -f "$GSOCK"
    env SIMCTL_CHILD_XC_IPC_SERVE="$SVCN" xcrun simctl spawn "$UDID" "$bin" "$@" > "$work/$log" 2>&1 &
    WPID=$!
}
wait_sock() { # socket path
    local i
    for i in $(seq 1 150); do
        [ -S "$1" ] && { sleep 0.3; return 0; }
        sleep 0.1
    done
    return 1
}
stop_w() { # the idle worker exits 2 s after its last client; the probe must not be a client until it has
    local i
    for i in 1 2 3 4 5; do
        sleep 4
        run sim "$AEXE" status
        if [ "$OUT" = "status notInstalled" ]; then
            kill "$WPID" 2>/dev/null
            return 0
        fi
    done
    return 1
}

# S1: the full call sequence against the fresh worker; it crashes at the end.
start_w w1.log "$WEXE" idle
wait_sock "$GSOCK" || bad "S1" "the worker made no socket at $GSOCK: $(head -c 300 "$work/w1.log")"
run sim "$AEXE"
want_exact "S1 full sequence" "client: start
add: 5 (none)
echo: hi! (none)
empty: (nil) (nothing to echo)
notes: 2 (none)
digest: 10 4 ro=1 (none)
make: 3 7 ro=1 (none)
forward: 21 3 ro=1 (none)
big make: 1048576 ro=1 (none)
seal: worker secret=1 ro=1; reply secret=1 ro=1 (none)
seal: reply 4 plain ABC!
sealed after send: length 0 bytes null
plainbuf: secret=0 (none)
crash: an error (interrupted)
after crash: 0 (notInstalled)
client: done"

# S2: a restarted worker; the client connects again, and onClientGone counts.
start_w w2.log "$WEXE" idle
wait_sock "$GSOCK" || bad "S2" "restarted worker made no socket: $(head -c 300 "$work/w2.log")"
run sim "$AEXE" add
want_exact "S2 add after restart" "add: 15 (none)"
sleep 0.5
sim "$AEXE" gone > /dev/null 2>&1
sleep 0.5
run sim "$AEXE" gonecount
want_exact "S2 onClientGone" "gone 2 (none)"
stop_w && ok "S2 exitWhenIdle" || bad "S2 exitWhenIdle" "the idle worker was still running after 20 s"

# S3: requirement kinds the client puts on the worker.
start_w w3.log "$WEXE" idle
wait_sock "$GSOCK" || bad "S3" "worker made no socket: $(head -c 300 "$work/w3.log")"
run sim "$AEXE" req none
want_exact "S3 req none" "req none: 5 (none) (none)"
run sim "$AEXE" req ent
want_exact "S3 req entitlement" "req ent: 5 (none) (none)"
run sim "$AEXE" req rightid
want_exact "S3 req signingIdentity" "req rightid: 5 (none) (none)"
run sim "$AEXE" req wrongid
want_line "S3 req wrong signingIdentity" '^req wrongid: 0 \(authenticationFailed\) \(IPC: the worker fails the requirement: it is signed as org\.compile_xc\.ipcapp\.worker, not org\.example\.someone\.else\)$'
run sim "$AEXE" req team
want_line "S3 req team" '^req team: 0 \(authenticationFailed\) \(IPC: the worker fails the requirement: it carries no team identifier'
stop_w || bad "S3" "the worker did not exit when idle"

# S4: a worker requiring the signing identity only the marker app's
# executable has.
start_w w4.log "$WEXE" marker idle
wait_sock "$GSOCK" || bad "S4" "worker made no socket: $(head -c 300 "$work/w4.log")"
run sim "$AEXE" add
want_exact "S4 unmarked client refused" "add: 0 (IPC: the worker refused this program: it does not meet the worker's requirement)"
sleep 0.3
want_log "S4 refusal reason in the worker's log" "$work/w4.log" "refused a client \(pid [0-9]+\): it is signed as org\.compile_xc\.ipcapp, not org\.compile_xc\.ipcmarker"
run sim "$MEXE" add
want_exact "S4 marked client accepted" "add: 15 (none)"
stop_w || bad "S4" "the worker did not exit when idle"

# S5: a worker requiring an entitlement nobody has.
start_w w5.log "$WEXE" deny idle
wait_sock "$GSOCK" || bad "S5" "worker made no socket: $(head -c 300 "$work/w5.log")"
run sim "$AEXE" add
want_exact "S5 the app refused" "add: 0 (IPC: the worker refused this program: it does not meet the worker's requirement)"
run sim "$MEXE" add
want_exact "S5 the marker app refused" "add: 0 (IPC: the worker refused this program: it does not meet the worker's requirement)"
stop_w || bad "S5" "the worker did not exit when idle"

# S6: status and install.
run sim "$AEXE" status
want_exact "S6 status, nothing running" "status notInstalled"
start_w w6.log "$WEXE" idle
wait_sock "$GSOCK" || bad "S6" "worker made no socket: $(head -c 300 "$work/w6.log")"
run sim "$AEXE" status
want_exact "S6 status, running" "status running"
run sim "$AEXE" install
want_exact "S6 install" "install own: installed
install other: IPC.install: no app extension in this app's PlugIns serves 'org.example.other'; build the app with --emit-app --app-extension
uninstall: IPC.uninstall: an app extension is installed and removed with its app; there is nothing to uninstall"
stop_w || bad "S6" "the worker did not exit when idle"

# S7: same-user mode under XC_IPC_DIR, with unsigned binaries.
mkdir -p "$work/sock"
enve() { env SIMCTL_CHILD_XC_IPC_DIR="$work/sock" "$@"; }
env SIMCTL_CHILD_XC_IPC_DIR="$work/sock" SIMCTL_CHILD_XC_IPC_SERVE="$SVCN" \
    xcrun simctl spawn "$UDID" "$WPLAIN" idle > "$work/w7.log" 2>&1 &
WPID=$!
wait_sock "$work/sock/$SVCN.sock" || bad "S7" "plain worker made no socket: $(head -c 300 "$work/w7.log")"
run enve xcrun simctl spawn "$UDID" "$PLAIN" dir
want_exact "S7 dir from XC_IPC_DIR" "dir $work/sock"
run enve xcrun simctl spawn "$UDID" "$PLAIN" req none
want_exact "S7 plain req none" "req none: 5 (none) (none)"
run enve xcrun simctl spawn "$UDID" "$PLAIN" add
want_exact "S7 plain same-user add" "add: 15 (none)"
run enve xcrun simctl spawn "$UDID" "$PLAIN" req ent
want_exact "S7 plain req entitlement refused" "req ent: 0 (authenticationFailed) (IPC: the worker fails the requirement: it does not have the entitlement com.apple.security.application-groups)"
for i in 1 2 3 4 5; do
    sleep 4
    run enve xcrun simctl spawn "$UDID" "$PLAIN" status
    [ "$OUT" = "status notInstalled" ] && break
done
if [ "$OUT" = "status notInstalled" ]; then ok "S7 plain worker exitWhenIdle"; else bad "S7" "plain worker still running after 20 s: $OUT"; fi
kill "$WPID" 2>/dev/null
run enve xcrun simctl spawn "$UDID" "$PLAIN" add
want_exact "S7 nothing serves" "add: 0 (IPC: nothing serves '$SVCN')"
run sim "$PLAIN" dir
want_exact "S7 plain dir without a group" "dir (none)"
run sim "$PLAIN" add
want_exact "S7 plain without a group or XC_IPC_DIR" "add: 0 (IPC: this program is not in an app group (com.apple.security.application-groups); an iOS worker is reached through its app group's container)"

# S8: a call over the worker's 1 MB limit, then a small one that works.
start_w w8.log "$WEXE" idle
wait_sock "$GSOCK" || bad "S8" "worker made no socket: $(head -c 300 "$work/w8.log")"
run sim "$AEXE" big
want_line "S8 big call tooLarge" '^big: \(nil\) \(tooLarge\) \(IPC: the message is [0-9]+ bytes, more than the limit of 1048576\)$'
want_line "S8 small call after the big one" '^after big: 2 \(none\)$'
stop_w || bad "S8" "the worker did not exit when idle"

[ $fail = 0 ] && echo "== ipc-ios: passed ==" || echo "== ipc-ios: FAILED =="
exit $fail
