#!/bin/sh
# run_screensaver.sh — the screensaver-cover gates (appkit-, gtk-, win32-screensaver): test_uxscreensaver.xc,
# one source, built for each desktop backend: displays listed, the cover opened by the idle clock, the
# content drawn, input dismissed and consumed, show/hide/stop, and the timer opening it; on Win32
# test_scrhost.xc: the .scr host modes (/p embedded preview, /c owned settings window, /s show); and on
# Linux X11 (under Xvfb, libUXGtk.so with libUXX11.c) test_x11hack.xc: the xscreensaver hack drawing
# into a foreign X11 window ($XSCREENSAVER_WINDOW or -window-id), following its resize, exiting 0 when
# it is destroyed or unmapped.  On macOS the .saver bridge also runs (run_saver.sh: test_saver_bridge.xc
# with UXSaverView.m and test_saver_view.m).  AppKit runs interactive (through UX_MAC_GUI_HOST when set)
# and headless (UX_HEADLESS); GTK and Win32 once (each window needs its display server: X11/Wayland, or
# Wine).  The headless leg runs on this Mac (no window is shown); the others go through UX_MAC_GUI_HOST
# when it is set.  Each leg skips cleanly when its platform is absent.
#   sh run_screensaver.sh [appkit|gtk|win32|x11|saver|all]
set -u
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
leg=${1:-all}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fails=0
# the launchers: a binary, then the NAME=value pairs it runs with
mac_leg() { bin=$1; shift; ux_mac_run -t 90 "$@" "$bin"; }
# headless paints offscreen with no window on any screen: run here, even when UX_MAC_GUI_HOST is set
local_leg() { bin=$1; shift; perl -e 'alarm 90; exec @ARGV' env "$@" "$bin"; }
win_leg() { bin=$1; shift; env WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d" "$@" timeout 90 wine "$bin"; }
run_leg() { # name, the launcher, the binary, the modes
  name=$1; launch=$2; bin=$3; shift 3
  f=0
  for mode in "$@"; do
    case $mode in
      gui)      out=$($launch "$bin" 2>&1) ;;
      headless) out=$(local_leg "$bin" UX_HEADLESS=1 2>&1) ;;
    esac
    echo "$out" | grep -a '^  (\|^PASS\|^FAIL' | sed "s/^/  [$mode] /"
    echo "$out" | grep -aq '^PASS' || f=$((f + 1))
  done
  fails=$((fails + f))
  echo "== $name-screensaver: $([ $f = 0 ] && echo OK || echo FAILED) =="
}
if [ "$leg" = all ] || [ "$leg" = appkit ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
     "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
  "$xcc" -A arm64 -I "$here" "$here/test_uxscreensaver.xc" -Xlinker "$work/libUXAppKit.dylib" \
     -framework Cocoa -framework OpenGL -o "$work/ss_appkit" -q
  run_leg appkit mac_leg "$work/ss_appkit" gui headless
fi
if [ "$leg" = all ] || [ "$leg" = appkit ] || [ "$leg" = saver ]; then
  if [ "$(uname -s)" = Darwin ]; then
    if sh "$here/run_saver.sh"; then echo "== saver-view: OK =="; else echo "== saver-view: FAILED =="; fails=$((fails + 1)); fi
  else
    echo "== saver-view: skipped (not macOS) =="
  fi
fi
if [ "$leg" = all ] || [ "$leg" = gtk ]; then
  if pkg-config --exists gtk4 2>/dev/null; then
    cc -dynamiclib -install_name "$work/libUXGtk.dylib" "$here/libUXGtk.c" $(pkg-config --cflags --libs gtk4) -o "$work/libUXGtk.dylib"
    "$xcc" -A arm64 -D UX_GTK -I "$here" "$here/test_uxscreensaver.xc" -Xlinker "$work/libUXGtk.dylib" -o "$work/ss_gtk" -q
    run_leg gtk mac_leg "$work/ss_gtk" gui
  else
    echo "== gtk-screensaver: skipped (no gtk4) =="
  fi
fi
if [ "$leg" = all ] || [ "$leg" = win32 ]; then
  if command -v wine >/dev/null 2>&1; then
    "$xcc" -A win64 -I "$here" "$here/test_uxscreensaver.xc" -o "$work/ss.exe" -q
    run_leg win32 win_leg "$work/ss.exe" gui
    # Windows .scr hosting: the embedded /p preview, the owned /c settings window, /s show
    "$xcc" -A win64 -I "$here" "$here/test_scrhost.xc" -o "$work/scrhost.exe" -q
    out=$(win_leg "$work/scrhost.exe" 2>&1)
    echo "$out" | grep -a '^PASS\|^FAIL\|^  FAIL' | sed "s/^/  [scr host] /"
    if echo "$out" | grep -aq '^PASS'; then echo "== win32-scrhost: OK =="; else echo "== win32-scrhost: FAILED =="; fails=$((fails + 1)); fi
  else
    echo "== win32-screensaver: skipped (no wine) =="
  fi
fi
if [ "$leg" = all ] || [ "$leg" = x11 ]; then
  if [ "$(uname -s)" = Linux ] && pkg-config --exists gtk4 2>/dev/null && command -v Xvfb >/dev/null 2>&1; then
    cc -shared -fPIC -O1 -I "$here" "$here/libUXGtk.c" $(pkg-config --cflags --libs gtk4) -ldl -o "$work/libUXGtk.so"
    (cd "$work" && "$xcc" -D UX_GTK -I "$here" "$here/test_x11hack.xc" -Xlinker libUXGtk.so -o "$work/x11hack" -q)
    Xvfb :97 -screen 0 1024x768x24 >/dev/null 2>&1 &
    xvfb=$!
    sleep 1
    out=$(cd "$work" && DISPLAY=:97 LD_LIBRARY_PATH="$work" timeout 90 "$work/x11hack" 2>&1)
    kill $xvfb 2>/dev/null
    echo "$out" | grep -a '^  (\|^PASS\|^FAIL' | sed "s/^/  [x11] /"
    if echo "$out" | grep -aq '^PASS'; then echo "== x11-hack: OK =="; else echo "== x11-hack: FAILED =="; fails=$((fails + 1)); fi
  else
    echo "== x11-hack: skipped (not Linux, or no gtk4 or Xvfb) =="
  fi
fi
[ $fails = 0 ] || exit 1
