#!/bin/sh
# run_appkit_gl_nested.sh -- a GL view drawn where its box is, on AppKit, inside a container that draws on
# a surface of its own (a UXModelView part in a UXDocView) and at an offset in a plain window
# (test_appkit_gl_nested.xc).  Run where the other AppKit gates run (ux_mac_run).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-gl-nested: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-gl-nested: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" \
   -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_gl_nested.xc" -Xlinker "$work/libUXAppKit.dylib" \
   -framework Cocoa -framework OpenGL -o "$work/test_appkit_gl_nested" -q

echo "== appkit-gl-nested: running =="
got=$(ux_mac_run -t 60 "$work/test_appkit_gl_nested" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-gl-nested: FAIL =="; exit 1; }
echo "== appkit-gl-nested: OK =="
