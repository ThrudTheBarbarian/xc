#!/bin/sh
# run_token_press.sh -- a press on a composite control's own drawn area gives the keyboard to its editing
# part: past a token field's tokens (between their lines, where its text field has wrapped below them),
# or on a search field's magnifier; a press on a token still selects it, and makeFirstResponder on a
# composite lands in its text field.  token_press_body.xc's checks, run on the web driver under the node
# rig and on AppKit (here, or on UX_MAC_GUI_HOST); run_ios_token_press.sh runs them in the simulator.
# Each leg skips when its platform is absent.
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fails=0

if command -v node >/dev/null 2>&1; then
  echo "== token-press (web): building for wasm32 =="
  if "$xcc" -A wasm32 -I "$here" -o "$work/test_web_token_press" "$here/test_web_token_press.xc" -q; then
    got=$(node --require "$here/ux_web_node.js" "$work/test_web_token_press.js" 2>&1)
    printf '%s\n' "$got" | grep -a "FAIL\|PASS"
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== token-press (web): OK ==" || { echo "== token-press (web): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== token-press (web): FAILED (build) =="; fails=1
  fi
else
  echo "== token-press (web): skipped (no node) =="
fi

case "$(uname)" in
Darwin)
  echo "== token-press (AppKit): building the shim + the test =="
  mkdir -p "$work/mac"
  if cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/mac/libUXAppKit.dylib" "$here/libUXAppKit.m" \
       -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/mac/libUXAppKit.dylib" &&
     XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_appkit_token_press.xc" \
       -Xlinker "$work/mac/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/mac/test_appkit_token_press" -q; then
    got=$(ux_mac_run -t 30 "$work/mac/test_appkit_token_press" 2>/dev/null) || true
    printf '%s\n' "$got" | grep -a "FAIL\|PASS\|press at\|To "
    printf '%s\n' "$got" | grep -aq '^PASS' && echo "== token-press (AppKit): OK ==" || { echo "== token-press (AppKit): FAILED =="; printf '%s\n' "$got" | tail -40; fails=1; }
  else
    echo "== token-press (AppKit): FAILED (build) =="; fails=1
  fi
  ;;
*)
  echo "== token-press (AppKit): skipped (not macOS) =="
  ;;
esac

[ "$fails" = 0 ] && echo "== token-press: OK ==" || { echo "== token-press: FAILED =="; exit 1; }
