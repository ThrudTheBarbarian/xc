#!/bin/bash
# android.sh — IPC on Android: the IPC fixtures compile for the target, and
# the in-process ones run as APKs on a connected device or emulator
# (private:docs/Design/ipc.md §11, phase 7).
#
#   A1  every IPC fixture compiles with -A android -S (no device needed)
#   A2  one APK that serves its own package: built with --ipc-service and
#       --ipc-peer naming it; the manifest puts the service in its :ipc
#       process (no device needed)
#   A3  the in-process fixtures run as APKs: built with --emit-apk,
#       installed, launched, and their output (logcat tag xcapp) diffed
#       against the expected files
#   B   a worker APK (--ipc-service) and a client APK (--ipc-peer) talk over
#       Binder: calls, a remote error, one-way notes, SharedBuffers (plain
#       and secret), and the worker exiting mid-call followed by a reconnect
#   C   the one-APK app: its activity's main is the client and the service's
#       process serves, the same expected output as B
#
# Skips the run cleanly when ANDROID_HOME (or ~/Library/Android/sdk) has no
# adb, or adb sees no device.
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc}
[ -x "$XC" ] || { echo "== ipc-android: FAILED: $XC is not built =="; exit 1; }
A="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$A/platform-tools/adb"

work=$(mktemp -d /tmp/xc-ipc-android.XXXXXX)
trap 'rm -rf "$work"' EXIT
fail=0

# A1: compile every IPC fixture for the target, no device needed.
for f in tests/fixtures/ipc_*.xc; do
    b=$(basename "$f" .xc)
    if ! "$XC" -q -A android -H . -S -o "$work/$b.s" "$f" 2> "$work/$b.err"; then
        echo "FAIL $b: -A android -S: $(sed 's/\x1b\[[0-9;]*m//g' "$work/$b.err" | grep -m1 'error' | cut -c1-160)"
        fail=1
    fi
done
[ $fail = 0 ] && echo "A1 compile: $(ls tests/fixtures/ipc_*.xc | wc -l | tr -d ' ') fixtures for android"

# A2: one APK serving and using its own package: the service is in its :ipc
# process, with the signature permission and the library its meta-data names.
bo=org.compile_xc.ipcone
one_ok=0
if ! "$XC" -q -A android --emit-apk -H . -o "$work/one.apk" \
        --bundle-id "$bo" --ipc-service "$bo" --ipc-peer "$bo" tests/ipc/android_oneapk.xc \
        2> "$work/one.build"; then
    echo "FAIL one-APK --emit-apk: $(sed 's/\x1b\[[0-9;]*m//g' "$work/one.build" | grep -m1 'error' | cut -c1-160)"
    fail=1
else
    one_ok=1
    AAPT2=$(ls -d "$A"/build-tools/*/aapt2 2>/dev/null | tail -1)
    if [ -n "$AAPT2" ] && [ -x "$AAPT2" ]; then
        "$AAPT2" dump xmltree --file AndroidManifest.xml "$work/one.apk" > "$work/one.xml" 2>&1
        if grep -q 'process(0x01010011)=":ipc"' "$work/one.xml"; then :; else
            echo "FAIL one-APK: the service is not in the :ipc process: $(grep -m2 -A4 'XcIPCService' "$work/one.xml" | tr '\n' ' ' | cut -c1-200)"
            fail=1
        fi
        if grep -q "uses-permission" "$work/one.xml" && grep -q "XC_IPC" "$work/one.xml"; then :; else
            echo "FAIL one-APK: no uses-permission for its own XC_IPC permission"
            fail=1
        fi
    fi
fi
# A client naming its own package needs the service there too.
if "$XC" -q -A android --emit-apk -H . -o "$work/none.apk" --bundle-id "$bo" --ipc-peer "$bo" \
        tests/ipc/android_oneapk.xc > "$work/none.out" 2>&1; then
    echo "FAIL one-APK: --ipc-peer naming the own package without --ipc-service was accepted"
    fail=1
elif grep -q "needs --ipc-service" "$work/none.out"; then :; else
    echo "FAIL one-APK: --ipc-peer own package error: $(head -1 "$work/none.out" | cut -c1-160)"
    fail=1
fi
[ $fail = 0 ] && echo "A2 one-APK: manifest service process :ipc, own peer needs service"

# A3: run the in-process fixtures on a device.
if [ ! -x "$ADB" ]; then
    echo "== ipc-android: SKIPPED run (no adb at $ADB; set ANDROID_HOME) =="
    exit $fail
fi
if ! "$ADB" get-state > /dev/null 2>&1; then
    echo "== ipc-android: SKIPPED run (no Android device or emulator) =="
    exit $fail
fi

run_apk() {
    pkg=$1
    out=$2
    "$ADB" logcat -c
    "$ADB" shell am start -S --activity-clear-task -n "$pkg/android.app.NativeActivity" > /dev/null 2>&1
    for i in $(seq 1 120); do
        "$ADB" logcat -d -s xcapp | grep -q "=== xc finished ===" && break
        sleep 0.5
    done
    "$ADB" logcat -d -s xcapp | sed 's/^.*xcapp *: //' | awk '
        /^=== xc start ===$/ { on = 1; next }
        /^=== xc finished ===$/ { on = 0 }
        on { print }' > "$out"
}

run_fixture() {
    b=$1
    src="tests/fixtures/$b.xc"
    exp="tests/fixtures/$b.expected.out"
    apk="$work/$b.apk"
    pkg="org.compile_xc.$b"
    if ! "$XC" -q -A android --emit-apk -H . -o "$apk" "$src" 2> "$work/$b.build"; then
        echo "FAIL $b: --emit-apk: $(sed 's/\x1b\[[0-9;]*m//g' "$work/$b.build" | grep -m1 'error' | cut -c1-160)"
        return 1
    fi
    "$ADB" uninstall "$pkg" > /dev/null 2>&1
    if ! "$ADB" install "$apk" > "$work/$b.install" 2>&1; then
        echo "FAIL $b: adb install: $(tail -1 "$work/$b.install")"
        return 1
    fi
    run_apk "$pkg" "$work/$b.out"
    "$ADB" uninstall "$pkg" > /dev/null 2>&1
    if cmp -s "$work/$b.out" "$exp"; then
        echo "PASS $b"
        return 0
    fi
    echo "FAIL $b: output differs"
    diff -u "$exp" "$work/$b.out" | head -12
    return 1
}

for b in ipc_inprocess ipc_events ipc_sharedbuffer ipc_secret ipc_secret_hash ipc_secret_sharedbuffer; do
    run_fixture "$b" || fail=1
done

# B: a worker APK serves over Binder and a client APK binds to it.
bw=org.compile_xc.ipcworker
bc=org.compile_xc.ipcclient
"$ADB" uninstall "$bw" > /dev/null 2>&1
"$ADB" uninstall "$bc" > /dev/null 2>&1
if ! "$XC" -q -A android --emit-apk -H . -o "$work/worker.apk" \
        --bundle-id "$bw" --ipc-service "$bw" tests/ipc/android_worker.xc \
        2> "$work/worker.build"; then
    echo "FAIL binder: worker --emit-apk: $(sed 's/\x1b\[[0-9;]*m//g' "$work/worker.build" | grep -m1 'error' | cut -c1-160)"
    fail=1
elif ! "$XC" -q -A android --emit-apk -H . -o "$work/client.apk" \
        --bundle-id "$bc" --ipc-peer "$bw" tests/ipc/android_client.xc \
        2> "$work/client.build"; then
    echo "FAIL binder: client --emit-apk: $(sed 's/\x1b\[[0-9;]*m//g' "$work/client.build" | grep -m1 'error' | cut -c1-160)"
    fail=1
elif ! "$ADB" install "$work/worker.apk" > "$work/worker.install" 2>&1; then
    echo "FAIL binder: worker install: $(tail -1 "$work/worker.install")"
    fail=1
elif ! "$ADB" install "$work/client.apk" > "$work/client.install" 2>&1; then
    echo "FAIL binder: client install: $(tail -1 "$work/client.install")"
    fail=1
else
    run_apk "$bc" "$work/binder.out"
    if cmp -s "$work/binder.out" tests/ipc/android_binder.expected; then
        echo "PASS binder"
    else
        echo "FAIL binder: output differs"
        diff -u tests/ipc/android_binder.expected "$work/binder.out" | head -20
        fail=1
    fi
fi
"$ADB" uninstall "$bw" > /dev/null 2>&1
"$ADB" uninstall "$bc" > /dev/null 2>&1

# C: the one-APK app: its activity is the client, its :ipc service process
# serves, and its output is the same as B's.
if [ $one_ok = 1 ]; then
    "$ADB" uninstall "$bo" > /dev/null 2>&1
    if ! "$ADB" install "$work/one.apk" > "$work/one.install" 2>&1; then
        echo "FAIL one-APK: install: $(tail -1 "$work/one.install")"
        fail=1
    else
        run_apk "$bo" "$work/oneapk.out"
        if cmp -s "$work/oneapk.out" tests/ipc/android_binder.expected; then
            echo "PASS one-APK"
        else
            echo "FAIL one-APK: output differs"
            diff -u tests/ipc/android_binder.expected "$work/oneapk.out" | head -20
            fail=1
        fi
        "$ADB" shell am force-stop "$bo" > /dev/null 2>&1
        "$ADB" uninstall "$bo" > /dev/null 2>&1
    fi
fi

echo "--- ipc-android: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
