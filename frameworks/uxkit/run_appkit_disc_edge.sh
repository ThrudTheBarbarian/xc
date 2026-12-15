#!/bin/sh
# run_appkit_disc_edge.sh -- a small filled disc renders round on AppKit (test_appkit_disc_edge.xc):
# the edge of a 20px disc, built from curves and as a 40-point sub-pixel polygon, is within half a
# pixel of the true circle.  Runs through ux_mac_run (here, or on UX_MAC_GUI_HOST).
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh"
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" \
    -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/libUXAppKit.dylib" || exit 1
"$xcc" -A arm64 -I "$here" "$here/test_appkit_disc_edge.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL \
    -framework AVFoundation -o "$work/test_appkit_disc_edge" -q || exit 1
out=$(ux_mac_run -t 60 "$work/test_appkit_disc_edge" 2>&1) || true
printf '%s\n' "$out"
if printf '%s\n' "$out" | grep -q '^PASS'; then echo "== appkit-disc-edge: OK =="; else echo "== appkit-disc-edge: FAILED =="; exit 1; fi
