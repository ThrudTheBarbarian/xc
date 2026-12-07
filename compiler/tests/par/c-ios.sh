#!/bin/bash
# c-ios.sh — C programs for iOS and the iOS simulator (#1098): the headers
# are the iOS SDK's, the one the link reads its stubs from, so the system
# SQLite links by -lsqlite3. tests/par/c-ios/sql.c (an in-memory database, a
# transaction, a sum and a text query) is built for ios-sim and run in a
# booted simulator when there is one (simctl spawn), against clang's result
# on this Mac; the device build (-A ios) is checked by its load commands
# (iOS platform, the system SQLite and libSystem), there being no device to
# run it. Skipped without Xcode's iOS SDKs.
#
#   bash tests/par/c-ios.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
[ "$(uname -s)" = Darwin ] || { echo "--- c-ios: skipped (not macOS) ---"; exit 0; }
xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1 || { echo "--- c-ios: skipped (no iOS SDK) ---"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/c-ios/sql.c
fail=0
clang -O2 -o "$W/ref" "$F" -lsqlite3 || { echo "FAIL c-ios: clang does not build sql.c"; exit 1; }
want=$("$W/ref")
for a in ios-sim ios; do
    "$XC" -q -O2 -A $a -H . -o "$W/sql.$a" "$F" -lsqlite3 > "$W/b.$a" 2>&1 \
        || { echo "FAIL c-ios: does not build for $a"; grep -v warning "$W/b.$a" | head -3; fail=1; continue; }
    lc=$(otool -l "$W/sql.$a")
    plat=$(echo "$lc" | awk '/LC_BUILD_VERSION/{f=1} f && /platform/{print $2; exit}')
    wantp=$([ $a = ios ] && echo 2 || echo 7)
    [ "$plat" = "$wantp" ] || { echo "FAIL c-ios: $a's platform is ${plat:-none}, not $wantp"; fail=1; }
    echo "$lc" | grep -q 'libsqlite3' || { echo "FAIL c-ios: $a does not load the system SQLite"; fail=1; }
    echo "$lc" | grep -q 'libSystem' || { echo "FAIL c-ios: $a does not load libSystem"; fail=1; }
done
dev=$(xcrun simctl list devices booted 2>/dev/null | grep -oE '\([0-9A-F-]{36}\)' | head -1 | tr -d '()')
if [ -n "$dev" ] && [ -x "$W/sql.ios-sim" ]; then
    got=$(timeout 60 xcrun simctl spawn "$dev" "$W/sql.ios-sim" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL c-ios: in the simulator: want '$want', got '$got'"; fail=1; }
else
    echo "c-ios: no booted simulator; the ios-sim build is not run"
fi
[ $fail = 0 ] && echo "--- c-ios: ok ---"
exit $fail
