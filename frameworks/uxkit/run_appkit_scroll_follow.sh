#!/bin/sh
# run_appkit_scroll_follow.sh -- native controls (a text field, a button, a text view) inside a
# scrolled UXScrollView document follow the scroll on AppKit, in capture mode and in a real window
# (test_appkit_scroll_follow.xc).  Run where the other AppKit gates run (ux_mac_run).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-scroll-follow: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_scroll_follow.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_scroll_follow" -q
fail=0
for mode in 1 0; do
  got=$(ux_mac_run -t 30 UX_SCROLL_FOLLOW_CAPTURE=$mode "$work/test_appkit_scroll_follow" 2>/dev/null) || true
  printf '%s\n' "$got"
  printf '%s\n' "$got" | grep -q '^PASS' || fail=1
done
[ $fail = 0 ] && echo "== appkit-scroll-follow: OK ==" || { echo "== appkit-scroll-follow: FAIL =="; exit 1; }
