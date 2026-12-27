#!/bin/sh
# run_appkit_quit_question.sh -- may the app quit now? On AppKit: applicationShouldQuit before the
# last window closes and before AppKit quits the app (applicationShouldTerminate:), now/cancel/later.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-quit-question: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-quit-question: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
XCC_HOME="$here/../../compiler" "$xcc" -A arm64 -I "$here" "$here/test_quit_question.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_quit_question" -q

echo "== appkit-quit-question: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_quit_question" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-quit-question: FAIL =="; exit 1; }
echo "== appkit-quit-question: OK =="
