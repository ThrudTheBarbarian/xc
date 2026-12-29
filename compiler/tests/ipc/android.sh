#!/bin/bash
# android.sh — IPC on Android: the IPC fixtures compile for the target, and
# the in-process ones run as APKs on a connected device or emulator
# (private:docs/Design/ipc.md §11, phase 7).
#
#   A1  every IPC fixture compiles with -A android -S (no device needed)
#   A2  the in-process fixtures run as APKs: built with --emit-apk,
#       installed, launched, and their output (logcat tag xcapp) diffed
#       against the expected files
#   B   a worker APK (--ipc-service) and a client APK (--ipc-peer) talk over
#       Binder: calls, a remote error, one-way notes, SharedBuffers (plain
#       and secret), and the worker exiting mid-call followed by a reconnect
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

# A2: run the in-process fixtures on a device.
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

echo "--- ipc-android: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
