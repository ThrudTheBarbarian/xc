#!/bin/sh
# run_appkit_sourcelist.sh -- UXOutlineView's source-list look on a native NSOutlineView: the sidebar
# style, group rows, SF Symbols and badges, read back from the native rows.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-sourcelist: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-sourcelist: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_sourcelist.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_sourcelist" -q
echo "== appkit-sourcelist: running (headless) =="
out=$(ux_mac_run -t 30 "$work/test_appkit_sourcelist")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-sourcelist: FAIL =="; exit 1; }
echo "== appkit-sourcelist: OK =="
