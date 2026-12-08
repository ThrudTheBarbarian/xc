#!/bin/sh
# run_appkit_rsc_relayout.sh -- a JSON form changed from code and relaid out, on AppKit: a hidden
# self-drawn view shown, the native views below it moved, a grown button title measured again.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-rsc-relayout: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-rsc-relayout: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_rsc_relayout.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_rsc_relayout" -q

echo "== appkit-rsc-relayout: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_rsc_relayout" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-rsc-relayout: FAIL =="; exit 1; }
echo "== appkit-rsc-relayout: OK =="
