#!/bin/sh
# run_composite_resize.sh -- a composite control (a search field, a token field, a tab view, a split view)
# lays its parts out again whenever its own size changes, however it changes: setFrame from the app or a
# form's layout rules, or the springs pass of a window resize.  The checks are composite_resize_body.xc's,
# run on the web driver under the node rig and on AppKit (here, or on UX_MAC_GUI_HOST), where a narrow
# window's search field must also end 8 points short of the edge in the snapshot.  The iOS leg, with a
# phone form and a real screenshot, is run_ios_composite_resize.sh.  Each leg skips when its platform is
# absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fails=0

if command -v node >/dev/null 2>&1; then
  echo "== composite-resize (web): building for wasm32 =="
  if "$xcc" -A wasm32 -I "$here" -o "$work/test_web_composite_resize" "$here/test_web_composite_resize.xc" -q; then
    got=$(node --require "$here/ux_web_node.js" "$work/test_web_composite_resize.js" 2>&1)
    printf '%s\n' "$got" | grep -a "FAIL\|PASS"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== composite-resize (web): OK ==" || { echo "== composite-resize (web): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== composite-resize (web): FAILED (build) =="; fails=1
  fi
else
  echo "== composite-resize (web): skipped (no node) =="
fi

case "$(uname)" in
Darwin)
  echo "== composite-resize (AppKit): building the shim + the test =="
  mkdir -p "$work/mac"
  if cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/mac/libUXAppKit.dylib" "$here/libUXAppKit.m" \
       -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/mac/libUXAppKit.dylib" &&
     XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_composite_resize.xc" \
       -Xlinker "$work/mac/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/mac/test_appkit_composite_resize" -q; then
    got=$(ux_mac_run -t 30 "$work/mac/test_appkit_composite_resize" 2>/dev/null) || true
    printf '%s\n' "$got" | grep -a "FAIL\|PASS\|narrow window"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== composite-resize (AppKit): OK ==" || { echo "== composite-resize (AppKit): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== composite-resize (AppKit): FAILED (build) =="; fails=1
  fi
  ;;
*)
  echo "== composite-resize (AppKit): skipped (not macOS) =="
  ;;
esac

[ "$fails" = 0 ] && echo "== composite-resize: OK ==" || { echo "== composite-resize: FAILED =="; exit 1; }
