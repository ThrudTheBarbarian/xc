#!/bin/sh
# run_appkit_window_frame.sh -- UXWindow.setFrame on AppKit: the native window moves and takes the new
# content size, and the content is laid out again for it.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-window-frame: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-window-frame: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" -D FRAME_APPKIT "$here/test_window_frame.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_window_frame" -q

echo "== appkit-window-frame: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_window_frame" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-window-frame: FAIL =="; exit 1; }
echo "== appkit-window-frame: OK =="
