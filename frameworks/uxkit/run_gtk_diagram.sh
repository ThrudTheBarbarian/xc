#!/bin/sh
# run_gtk_diagram.sh -- UXDiagramView on GTK (test_diagram_view.xc -D DG_GTK), with Homebrew's gtk4,
# where the other GUI gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
pkg-config --exists gtk4 2>/dev/null || { echo "== gtk-diagram: skipped (no gtk4) =="; exit 0; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -dynamiclib -install_name "$work/libUXGtk.dylib" "$here/libUXGtk.c" \
    $(pkg-config --cflags --libs gtk4) -o "$work/libUXGtk.dylib"
"$xcc" -A arm64 -I "$here" -D DG_GTK "$here/test_diagram_view.xc" -Xlinker "$work/libUXGtk.dylib" -o "$work/test_diagram_view" -q
out=$(ux_mac_run -t 60 "$work/test_diagram_view" 2>&1 | grep -v Warning) || true
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== gtk-diagram: FAILED =="; exit 1; }
echo "== gtk-diagram: OK =="
