#!/bin/sh
# run_appkit_window_place.sh -- where a window is on AppKit: screenFrame reads back open and setFrame,
# and openOver centres a window over its parent.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-window-place: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-window-place: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_window_place.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_window_place" -q

echo "== appkit-window-place: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_window_place" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-window-place: FAIL =="; exit 1; }
echo "== appkit-window-place: OK =="
