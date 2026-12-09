#!/bin/sh
# run_appkit_edit_menu.sh -- Cmd-V/A/X/Z in a text field on AppKit with no menu bar of the app's:
# the driver's standard Edit menu takes them (and is added to an app's menu bar that has none).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-edit-menu: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-edit-menu: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_edit_menu.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_edit_menu" -q

echo "== appkit-edit-menu: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_edit_menu" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-edit-menu: FAIL =="; exit 1; }
echo "== appkit-edit-menu: OK =="
