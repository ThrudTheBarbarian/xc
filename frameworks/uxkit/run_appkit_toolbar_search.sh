#!/bin/sh
# run_appkit_toolbar_search.sh -- UXToolbar's search field on macOS: an NSSearchToolbarItem in the real
# NSToolbar, its text both ways, and the change and submit callbacks.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-toolbar-search: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-toolbar-search: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_toolbar_search.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_toolbar_search" -q
echo "== appkit-toolbar-search: running (interactive) =="
out=$(ux_mac_run -t 30 "$work/test_appkit_toolbar_search")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-toolbar-search: FAIL =="; exit 1; }
echo "== appkit-toolbar-search: OK =="
