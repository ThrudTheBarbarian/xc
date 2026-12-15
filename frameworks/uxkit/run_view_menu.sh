#!/bin/sh
# run_view_menu.sh -- a View menu: UXWindow full screen and toolbar visibility, the "fullscreen" and
# "toggleToolbar" roles, and a validator retitling an item (test_view_menu.xc, one source), built for
# each desktop backend.  Each leg skips cleanly when its platform is absent.
#   sh run_view_menu.sh [appkit|gtk|win32|web|all]
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
leg=${1:-all}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fails=0
check() { # name, output
  echo "$2" | grep -a '^--\|^  ok\|^  FAIL\|^PASS\|^FAIL'
  if echo "$2" | grep -aq '^PASS'; then echo "== $1-view-menu: OK =="; else echo "== $1-view-menu: FAILED =="; fails=$((fails + 1)); fi
}
if [ "$leg" = all ] || [ "$leg" = appkit ]; then
  mkdir -p "$work/appkit"
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name @executable_path/libUXAppKit.dylib \
     "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/appkit/libUXAppKit.dylib" 2>/dev/null
  "$xcc" -A arm64 -I "$here" "$here/test_view_menu.xc" -Xlinker "$work/appkit/libUXAppKit.dylib" \
     -framework Cocoa -framework OpenGL -o "$work/appkit/vm" -q 2>/dev/null
  check appkit "$(ux_mac_run -t 90 "$work/appkit/vm" 2>&1)"
fi
if [ "$leg" = all ] || [ "$leg" = gtk ]; then
  if pkg-config --exists gtk4 2>/dev/null; then
    mkdir -p "$work/gtk"
    cc -dynamiclib -install_name @executable_path/libUXGtk.dylib "$here/libUXGtk.c" $(pkg-config --cflags --libs gtk4) -o "$work/gtk/libUXGtk.dylib"
    "$xcc" -A arm64 -D UX_GTK -I "$here" "$here/test_view_menu.xc" -Xlinker "$work/gtk/libUXGtk.dylib" -o "$work/gtk/vm" -q 2>/dev/null
    check gtk "$(ux_mac_run -t 90 "$work/gtk/vm" 2>&1)"
  else
    echo "== gtk-view-menu: skipped (no gtk4) =="
  fi
fi
if [ "$leg" = all ] || [ "$leg" = win32 ]; then
  if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_view_menu.xc" -o "$work/vm.exe" -q 2>/dev/null
    check win32 "$(cd "$work" && WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" timeout 150 wine vm.exe 2>/dev/null | tr -d '\r')"
  else
    echo "== win32-view-menu: skipped (no wine) =="
  fi
fi
if [ "$leg" = all ] || [ "$leg" = web ]; then
  if command -v node >/dev/null 2>&1; then
    "$xcc" -A wasm32 -I "$here" "$here/test_view_menu.xc" -o "$work/vm" -q 2>/dev/null
    check web "$(timeout 120 node --require "$here/ux_web_node.js" "$work/vm.js" 2>&1)"
  else
    echo "== web-view-menu: skipped (no node) =="
  fi
fi
[ $fails = 0 ] || exit 1
