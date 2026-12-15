#!/bin/sh
# run_scripted_drag.sh -- the `scripted-drag` gate: whole drags from presses a test makes up
# (UXWindow.scriptDragTo / scriptDragHold / scriptDragRelease / dispatchDrag, scripted_drag_body.xc):
# a drawn view that follows its press, a long press, a press with no path (let go at once, as before), an
# inline toolbar item, and a view's own drag carried to a document.  Win32 under Wine and on real Windows
# (UX_WIN_HOST), and AppKit in a live window (ux_mac_run).  Each leg skips cleanly when its host or tool is absent.
_root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null)
[ -f "$_root/tools/build-env.sh" ] && . "$_root/tools/build-env.sh"
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
"$xcc" -A win64 -I "$here" -o "$work/test_win32_scripted_drag.exe" "$here/test_win32_scripted_drag.xc" -q
if command -v wine >/dev/null 2>&1; then
    echo "== scripted-drag: Win32 under Wine =="
    got=$(WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 90 wine "$work/test_win32_scripted_drag.exe" 2>/dev/null | tr -d '\r') || true
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== scripted-drag: Wine skipped (wine absent) =="
fi
if [ -n "${UX_WIN_HOST:-}" ] && ssh -o BatchMode=yes -o ConnectTimeout=5 "$UX_WIN_HOST" 'echo ok' >/dev/null 2>&1; then
    echo "== scripted-drag: real Windows =="
    got=$(sh "$here/tools/win_desktop_run.sh" "$work/test_win32_scripted_drag.exe" 90 2>&1 | tr -d '\r')
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1
else
    echo "== scripted-drag: real Windows skipped (no host) =="
fi
case "$(uname)" in
Darwin)
    mkdir -p "$work/ak"
    cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/ak/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/ak/libUXAppKit.dylib" 2>/dev/null
    "$xcc" -A arm64 -I "$here" "$here/test_appkit_scripted_drag.xc" -Xlinker "$work/ak/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/ak/test_appkit_scripted_drag" -q
    echo "== scripted-drag: AppKit =="
    got=$(ux_mac_run -t 60 "$work/ak/test_appkit_scripted_drag") || true
    printf '%s\n' "$got"
    printf '%s\n' "$got" | grep -q '^PASS' || fail=1 ;;
*) echo "== scripted-drag: AppKit skipped (not macOS) ==" ;;
esac
[ $fail = 0 ] && echo "== scripted-drag: OK ==" || { echo "== scripted-drag: FAILED =="; exit 1; }
