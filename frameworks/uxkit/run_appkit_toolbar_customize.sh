#!/bin/sh
# run_appkit_toolbar_customize.sh -- UXToolbar customisation in the real NSToolbar: AppKit's own palette
# with the app's default set, its changes reaching the model and saved, then a second launch restoring
# them; and the drawn sheet (dragging in, along and off) in a window on AppKit.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-toolbar-customize: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-toolbar-customize: building the shim + the tests =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_toolbar_customize.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_toolbar_customize" -q
"$xcc" -A arm64 -I "$here" "$here/test_toolbar_sheet.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_toolbar_sheet" -q
echo "== appkit-toolbar-customize: running (interactive) =="
out=$(ux_mac_run -t 30 "$work/test_appkit_toolbar_customize" save; ux_mac_run -t 30 "$work/test_appkit_toolbar_customize" restore;
      ux_mac_run -t 30 "$work/test_toolbar_sheet")
printf '%s\n' "$out"
n=$(printf '%s\n' "$out" | grep -c '^PASS' || true)
[ "$n" = 3 ] || { echo "== appkit-toolbar-customize: FAIL =="; exit 1; }
echo "== appkit-toolbar-customize: OK =="
