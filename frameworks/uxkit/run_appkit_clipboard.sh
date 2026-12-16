#!/bin/sh
# run_appkit_clipboard.sh -- UXPasteboard.general() is NSPasteboard's general pasteboard: text both ways
# and its change count; and with a private board in its place (setGeneral), the native fields and text
# view cut, copy and paste through it (the clipboard's contents are put back after).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-clipboard: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-clipboard: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_clipboard.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_clipboard" -q
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_clip_private.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_clip_private" -q

echo "== appkit-clipboard: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_clipboard" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-clipboard: FAIL =="; exit 1; }
echo "== appkit-clipboard: the native controls with a private board =="
got=$(ux_mac_run -t 20 "$work/test_appkit_clip_private" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-clipboard: FAIL (native, private board) =="; exit 1; }
echo "== appkit-clipboard: OK =="
