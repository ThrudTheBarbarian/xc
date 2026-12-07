#!/bin/sh
# run_cells_drawn.sh -- UXTableView's per-row heights, custom cell views and styled cells as the toolkit
# draws them (AppKit headless, where no native table is made): geometry, reuse and pixels.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== cells-drawn: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== cells-drawn: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_cells_drawn.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_cells_drawn" -q
echo "== cells-drawn: running (headless) =="
out=$(ux_mac_run -t 30 "$work/test_cells_drawn")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== cells-drawn: FAIL =="; exit 1; }
echo "== cells-drawn: OK =="
