#!/bin/sh
# run_appkit_appearance.sh -- UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on
# AppKit, switching only the test app's own appearance.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-appearance: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-appearance: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_appearance.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_appearance" -q

# Reduce Motion as the Mac running the test has it, read (never written) with defaults, for the test to
# compare UXAccessibility's answer with: 0 when the domain reads but has no reduceMotion (never switched
# on), x (no comparison) where the domain cannot be read at all.
readmotion='defaults read com.apple.universalaccess reduceMotion 2>/dev/null || { defaults read com.apple.universalaccess >/dev/null 2>&1 && echo 0; }'
if [ -n "${UX_MAC_GUI_HOST:-}" ] && [ "$UX_MAC_GUI_HOST" != local ]; then
    motion=$(ssh -o BatchMode=yes "$UX_MAC_GUI_HOST" "$readmotion" 2>/dev/null || true)
else
    motion=$(sh -c "$readmotion" 2>/dev/null || true)
fi
case "$motion" in 0|1) ;; *) motion=x ;; esac
echo "== appkit-appearance: running (Reduce Motion read as: $motion) =="
got=$(ux_mac_run -t 15 MOTION_EXPECT=$motion "$work/test_appkit_appearance" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-appearance: FAIL =="; exit 1; }
echo "== appkit-appearance: OK =="
