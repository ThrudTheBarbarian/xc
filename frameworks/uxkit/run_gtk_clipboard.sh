#!/bin/sh
# run_gtk_clipboard.sh -- UXPasteboard.general() on GTK 4: the clipboard's text, and its HTML and pictures both
# ways (clip_kinds_body.xc).  The window opens where ux_mac_run puts it (UX_MAC_GUI_HOST).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
pkg-config --exists gtk4 2>/dev/null || { echo "== gtk-clipboard: skipped (no gtk4) =="; exit 0; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== gtk-clipboard: building the shim + the test =="
cc -dynamiclib -install_name "$work/libUXGtk.dylib" "$here/libUXGtk.c" \
    $(pkg-config --cflags --libs gtk4) -o "$work/libUXGtk.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_gtk_clipboard.xc" \
    -Xlinker "$work/libUXGtk.dylib" -o "$work/gtk_clipboard" -q

echo "== gtk-clipboard: running =="
out=$(ux_mac_run "$work/gtk_clipboard" 2>&1 | grep -v Warning) || true
echo "$out"
echo "$out" | grep -q "^PASS\|^SKIP" || { echo "== gtk-clipboard: FAILED =="; exit 1; }
echo "== gtk-clipboard: OK =="
