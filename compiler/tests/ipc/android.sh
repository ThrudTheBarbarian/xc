#!/bin/bash
# android.sh — IPC on Android: the IPC fixtures compile for the target, and
# the in-process ones run as APKs on a connected device or emulator
# (private:docs/Design/ipc.md §11, phase 7).
#
#   A1  every IPC fixture compiles with -A android -S (no device needed)
#   A2  the in-process fixtures run as APKs: built with --emit-apk,
#       installed, launched, and their output (logcat tag xcapp) diffed
#       against the expected files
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
    "$ADB" logcat -c
    "$ADB" shell am start -S --activity-clear-task -n "$pkg/android.app.NativeActivity" > /dev/null 2>&1
    for i in $(seq 1 60); do
        "$ADB" logcat -d -s xcapp | grep -q "=== xc finished ===" && break
        sleep 0.5
    done
    "$ADB" logcat -d -s xcapp | sed 's/^.*xcapp *: //' | awk '
        /^=== xc start ===$/ { on = 1; next }
        /^=== xc finished ===$/ { on = 0 }
        on { print }' > "$work/$b.out"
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

echo "--- ipc-android: $([ $fail = 0 ] && echo pass || echo FAIL) ---"
exit $fail
