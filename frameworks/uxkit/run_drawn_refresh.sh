#!/bin/sh
# run_drawn_refresh.sh -- pull to refresh on a table the toolkit draws (the web, GEM), on AppKit with
# the pointer scripted.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== drawn-refresh: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== drawn-refresh: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_drawn_refresh.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_drawn_refresh" -q

echo "== drawn-refresh: running =="
got=$(ux_mac_run -t 15 "$work/test_drawn_refresh" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== drawn-refresh: FAIL =="; exit 1; }
echo "== drawn-refresh: OK =="
