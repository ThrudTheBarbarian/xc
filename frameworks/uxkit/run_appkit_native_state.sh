#!/bin/sh
# run_appkit_native_state.sh — the `appkit-native-state` gate (test_appkit_native_state.xc): a form's
# pop-ups and search field, loaded into a second window, show their titles and placeholder on AppKit,
# and a placeholder given after a field was made reaches it.  Runs through ux_mac_run.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
[ "$(uname)" = Darwin ] || { echo "== appkit-native-state: skipped (not macOS) =="; exit 0; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/mac"
echo "== appkit-native-state: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/mac/libUXAppKit.dylib" "$here/libUXAppKit.m" \
   -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/mac/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_native_state.xc" \
   -Xlinker "$work/mac/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/mac/test_appkit_native_state" -q
got=$(ux_mac_run -t 30 "$work/mac/test_appkit_native_state" 2>&1) || true
printf '%s\n' "$got" | grep -a "^  \|PASS\|FAIL" || true
printf '%s\n' "$got" | grep -aq '^PASS' || { echo "== appkit-native-state: FAILED (no PASS line) =="; printf '%s\n' "$got" | tail -20; exit 1; }
echo "== appkit-native-state: OK =="
