#!/bin/sh
# run_appkit_views.sh — the `appkit-views` gate: a private window left out of pictures of the screen, a
# quiet (borderless) button, and a native control cut to its clipping view, on AppKit
# (test_appkit_views.xc).  Skips off macOS.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-views: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-views: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -framework QuartzCore -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_views.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_views" -q
echo "== appkit-views: running =="
out=$(ux_mac_run "$work/test_appkit_views")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-views: FAIL =="; exit 1; }
echo "== appkit-views: PASS =="
