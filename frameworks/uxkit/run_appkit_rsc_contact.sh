#!/bin/sh
# run_appkit_rsc_contact.sh -- a mail client's contact sheet as a JSON form on AppKit: a title label
# set from code, a column stack of buttons with one hidden, changed and relaid out; every shown view's
# native control where the layout put it, and drawn (test_appkit_rsc_contact.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-rsc-contact: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-rsc-contact: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_rsc_contact.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_rsc_contact" -q

echo "== appkit-rsc-contact: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_rsc_contact" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-rsc-contact: FAIL =="; exit 1; }
echo "== appkit-rsc-contact: OK =="
