#!/bin/sh
# run_appkit_quit_nowindow.sh -- an app that stays with no window open (setQuitsWhenLastWindowCloses(false)) still
# ends, in [NSApp run]: by Cmd-Q through the menu's Quit (role "quit"), by app.quit(0), and by app.quit(0)
# after its last window has closed.  Each way runs against a time limit: a hang fails.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-quit-nowindow: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "@executable_path/libUXAppKit.dylib" "$here/libUXAppKit.m" \
    -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_quit_nowindow.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL \
    -o "$work/test_appkit_quit_nowindow" -q
fails=0
for way in cmdq quit nowin; do
    rc=0
    out=$(ux_mac_run -t 15 UX_QUIT_WAY=$way "$work/test_appkit_quit_nowindow" 2>&1) || rc=$?
    printf '%s\n' "$out" | sed "s/^/  [$way] /"
    if [ "$rc" -ge 124 ]; then
        echo "  FAIL $way: still running after 15 s (status $rc)"; fails=$((fails + 1)); continue
    fi
    case "$way" in
        cmdq) echo "  ok   $way: the process ended (status $rc)" ;;
        nowin) if printf '%s\n' "$out" | grep -q "after the last window: open 0, running 1" && printf '%s\n' "$out" | grep -q "^ENDED"; then
                   echo "  ok   $way: the app went on with no window, then app.quit ended it"
               else echo "  FAIL $way"; fails=$((fails + 1)); fi ;;
        *) if printf '%s\n' "$out" | grep -q "^ENDED"; then echo "  ok   $way: run returned and the process ended"
           else echo "  FAIL $way"; fails=$((fails + 1)); fi ;;
    esac
done
[ "$fails" = 0 ] || { echo "== appkit-quit-nowindow: FAILED =="; exit 1; }
echo "PASS: an app with no window still quits (AppKit)"
