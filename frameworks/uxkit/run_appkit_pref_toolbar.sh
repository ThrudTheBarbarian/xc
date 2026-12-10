#!/bin/sh
# run_appkit_pref_toolbar.sh -- a settings window's pane toolbar on macOS: selectable items in the real
# NSToolbar with the preference style, setSelectedItem shown, and a click selecting and firing.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-pref-toolbar: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-pref-toolbar: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_pref_toolbar.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_pref_toolbar" -q
echo "== appkit-pref-toolbar: running (interactive) =="
out=$(ux_mac_run -t 30 "$work/test_appkit_pref_toolbar")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-pref-toolbar: FAIL =="; exit 1; }
echo "== appkit-pref-toolbar: OK =="
