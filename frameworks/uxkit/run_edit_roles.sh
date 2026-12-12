#!/bin/sh
# run_edit_roles.sh — the Edit menu's roles reach a drawn view (test_edit_roles.xc): the responder
# chain, the menu's items validated and chosen, the shortcuts once.  On macOS with the AppKit driver in
# capture mode (no window shown), run where the other AppKit gates run (ux_mac_run: here, or on
# UX_MAC_GUI_HOST), and on win64 under Wine and wasm32 under node when they are present.  GTK:
# sh run_gtk_linux.sh test_edit_roles.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_edit_roles.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_edit_roles" -q
  out=$(ux_mac_run -t 60 "$work/test_edit_roles" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== edit-roles (AppKit): OK ==" || { echo "== edit-roles (AppKit): FAILED =="; fail=1; }
else
  echo "== edit-roles (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_edit_roles.exe" "$here/test_edit_roles.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_edit_roles.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== edit-roles (Win32, Wine): OK ==" || { echo "== edit-roles (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== edit-roles (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_edit_roles" "$here/test_edit_roles.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_edit_roles.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== edit-roles (web, node): OK ==" || { echo "== edit-roles (web, node): FAILED =="; fail=1; }
else
  echo "== edit-roles (web): skipped (no node) =="
fi
exit $fail
