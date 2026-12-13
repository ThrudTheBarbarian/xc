#!/bin/sh
# run_appkit_docview_compose.sh -- a compose document on AppKit (test_appkit_docview_compose.xc): plain text
# blocks, a selected part's ring clipped to its scroll view, the blocks laid out at a new width at once.
# Run where the other AppKit gates run (ux_mac_run).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-docview-compose: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-docview-compose: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" \
   -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_docview_compose.xc" -Xlinker "$work/libUXAppKit.dylib" \
   -framework Cocoa -framework OpenGL -o "$work/test_appkit_docview_compose" -q

echo "== appkit-docview-compose: running =="
got=$(ux_mac_run -t 60 "$work/test_appkit_docview_compose" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-docview-compose: FAIL =="; exit 1; }
echo "== appkit-docview-compose: OK =="
