#!/bin/sh
# run_gtk_choicesheet.sh — UXChoiceSheet on GTK 4 (a popover menu at the anchor; test_gtk_choicesheet.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
pkg-config --exists gtk4 2>/dev/null || { echo "== gtk-choicesheet: skipped (no gtk4) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== gtk-choicesheet: building the shim + the test =="
cc -dynamiclib -install_name "$work/libUXGtk.dylib" "$here/libUXGtk.c" \
    $(pkg-config --cflags --libs gtk4) -o "$work/libUXGtk.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_gtk_choicesheet.xc" \
    -Xlinker "$work/libUXGtk.dylib" -o "$work/gtk_choicesheet" -q

echo "== gtk-choicesheet: running =="
out=$(ux_mac_run "$work/gtk_choicesheet" 2>&1 | grep -v Warning) || true
echo "$out"
echo "$out" | grep -q "^PASS\|^SKIP" || { echo "== gtk-choicesheet: FAILED =="; exit 1; }
echo "== gtk-choicesheet: OK =="
