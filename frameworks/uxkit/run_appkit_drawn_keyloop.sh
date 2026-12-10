#!/bin/sh
# run_appkit_drawn_keyloop.sh -- a view the toolkit draws that takes the keyboard is in AppKit's Tab
# loop: Tab and Shift-Tab reach it between native fields, and a focus from code moves AppKit's.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-drawn-keyloop: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-drawn-keyloop: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_drawn_keyloop.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_drawn_keyloop" -q

echo "== appkit-drawn-keyloop: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_drawn_keyloop" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-drawn-keyloop: FAIL =="; exit 1; }
echo "== appkit-drawn-keyloop: OK =="
