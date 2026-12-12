#!/bin/sh
# run_appkit_diagram.sh -- UXDiagramView on AppKit (test_diagram_view.xc -D DG_APPKIT), in capture
# mode where the other AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST): what it draws,
# zoom and pan, hits and clicks, the accessibility items, and PNG, SVG and PDF export.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-diagram: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" -D DG_APPKIT "$here/test_diagram_view.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_diagram_view" -q
out=$(ux_mac_run -t 40 UX_PRINT_DIR="$work" "$work/test_diagram_view" 2>/dev/null) || true
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-diagram: FAILED =="; exit 1; }
echo "== appkit-diagram: OK =="
