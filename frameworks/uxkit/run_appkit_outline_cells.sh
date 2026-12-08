#!/bin/sh
# run_appkit_outline_cells.sh -- UXOutlineView's per-item heights and custom cell views on the native
# NSOutlineView (capture mode builds the real controls).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-outline-cells: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-outline-cells: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_outline_cells.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_outline_cells" -q
echo "== appkit-outline-cells: running (capture: native controls) =="
out=$(ux_mac_run -t 30 "$work/test_appkit_outline_cells")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-outline-cells: FAIL =="; exit 1; }
echo "== appkit-outline-cells: OK =="
