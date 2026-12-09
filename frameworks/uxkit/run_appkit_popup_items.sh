#!/bin/sh
# run_appkit_popup_items.sh -- a native popup whose items change after it was first shown gets
# them: added, removed and retitled.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-popup-items: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-popup-items: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_popup_items.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_popup_items" -q

echo "== appkit-popup-items: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_popup_items" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-popup-items: FAIL =="; exit 1; }
echo "== appkit-popup-items: OK =="
