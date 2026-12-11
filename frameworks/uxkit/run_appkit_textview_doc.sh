#!/bin/sh
# run_appkit_textview_doc.sh -- a text view laid out in a document: its content height follows its text
# and width, and read-only it refuses the user's typing but still selects (test_appkit_textview_doc.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-textview-doc: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-textview-doc: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_textview_doc.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_textview_doc" -q

echo "== appkit-textview-doc: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_textview_doc" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-textview-doc: FAIL =="; exit 1; }
echo "== appkit-textview-doc: OK =="
