#!/bin/sh
# run_appkit_many_scrolls.sh -- more native scroll views than the AppKit shim used to keep (128): each
# draws its document.  The window opens where ux_mac_run puts it (UX_MAC_GUI_HOST).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-many-scrolls: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-many-scrolls: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_many_scrolls.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_many_scrolls" -q
out=$(ux_mac_run -t 60 "$work/test_appkit_many_scrolls" 2>&1)
printf '%s\n' "$out" | grep -E '^(  \(|PASS|FAIL)' || true
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-many-scrolls: FAIL =="; exit 1; }
echo "== appkit-many-scrolls: OK =="
