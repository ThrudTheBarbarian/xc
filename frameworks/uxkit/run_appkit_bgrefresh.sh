#!/bin/sh
# run_appkit_bgrefresh.sh -- UXBackgroundRefresh on macOS: a refresh every 10 s run by the system's
# scheduler (the test waits up to a minute for it).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-bgrefresh: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-bgrefresh: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_bgrefresh.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_bgrefresh" -q
echo "== appkit-bgrefresh: running (interactive) =="
out=$(ux_mac_run -t 90 "$work/test_appkit_bgrefresh")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-bgrefresh: FAIL =="; exit 1; }
echo "== appkit-bgrefresh: OK =="
