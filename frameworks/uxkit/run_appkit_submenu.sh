#!/bin/sh
# Submenus on AppKit, headless (test_appkit_submenu.xc): nested NSMenus in the menu bar and a
# context menu, picks, key equivalents, enabling and checking.  macOS-only.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-submenu: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

echo "== appkit-submenu: compiling the ObjC shim + the menu smoke test for arm64 =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_submenu.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_submenu" -q 2>/dev/null

echo "== appkit-submenu: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_submenu" 2>/dev/null)
printf '%s\n' "$got"

if printf '%s\n' "$got" | grep -q '^PASS'; then
    echo "== appkit-submenu: PASS =="
else
    echo "== appkit-submenu: FAIL =="
    exit 1
fi
