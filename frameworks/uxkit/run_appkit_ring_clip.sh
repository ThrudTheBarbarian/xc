#!/bin/sh
# run_appkit_ring_clip.sh -- a drawn view in a scrolled UXScrollView document stays inside the scroll view
# on AppKit: a UXDocView's selected-part ring, and the focus ring round a part that takes the keyboard, in a
# real window and in capture mode (test_appkit_ring_clip.xc).  Run where the other AppKit gates run (ux_mac_run).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-ring-clip: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_ring_clip.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_ring_clip" -q
fail=0
for mode in 1 0; do
  got=$(ux_mac_run -t 30 UX_RING_CLIP_CAPTURE=$mode "$work/test_appkit_ring_clip" 2>/dev/null) || true
  printf '%s\n' "$got"
  printf '%s\n' "$got" | grep -q '^PASS' || fail=1
done
[ $fail = 0 ] && echo "== appkit-ring-clip: OK ==" || { echo "== appkit-ring-clip: FAIL =="; exit 1; }
