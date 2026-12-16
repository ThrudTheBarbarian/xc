#!/bin/sh
# run_setters_redraw.sh -- a control's setter that changes what it shows marks it for display, so the
# change reaches the screen (and a native control) on the run loop's next pass: a popup filled after it
# was first drawn is not left blank.  The checks are setters_redraw_body.xc's table, run on the web
# driver under the node rig and on AppKit (here, or on UX_MAC_GUI_HOST), where a native popup filled
# after it was shown must show its items after one ordinary pass.  Each leg skips when its platform is absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fails=0

if command -v node >/dev/null 2>&1; then
  echo "== setters-redraw (web): building for wasm32 =="
  if "$xcc" -A wasm32 -I "$here" -o "$work/test_web_setters_redraw" "$here/test_web_setters_redraw.xc" -q; then
    got=$(node --require "$here/ux_web_node.js" "$work/test_web_setters_redraw.js" 2>&1)
    printf '%s\n' "$got" | grep -a "FAIL\|PASS"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== setters-redraw (web): OK ==" || { echo "== setters-redraw (web): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== setters-redraw (web): FAILED (build) =="; fails=1
  fi
else
  echo "== setters-redraw (web): skipped (no node) =="
fi

case "$(uname)" in
Darwin)
  echo "== setters-redraw (AppKit): building the shim + the test =="
  mkdir -p "$work/mac"
  if cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/mac/libUXAppKit.dylib" "$here/libUXAppKit.m" \
       -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/mac/libUXAppKit.dylib" &&
     XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_setters_redraw.xc" \
       -Xlinker "$work/mac/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/mac/test_appkit_setters_redraw" -q; then
    got=$(ux_mac_run -t 30 "$work/mac/test_appkit_setters_redraw" 2>/dev/null) || true
    printf '%s\n' "$got" | grep -a "FAIL\|PASS\|native items"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== setters-redraw (AppKit): OK ==" || { echo "== setters-redraw (AppKit): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== setters-redraw (AppKit): FAILED (build) =="; fails=1
  fi
  ;;
*)
  echo "== setters-redraw (AppKit): skipped (not macOS) =="
  ;;
esac

[ "$fails" = 0 ] && echo "== setters-redraw: OK ==" || { echo "== setters-redraw: FAILED =="; exit 1; }
