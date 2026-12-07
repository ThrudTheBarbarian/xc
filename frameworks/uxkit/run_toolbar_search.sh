#!/bin/sh
# run_toolbar_search.sh -- UXToolbar's search field where the toolbar hosts it (AppKit headless, where
# the toolbar is drawn): placement, overflow, text, and the change and submit callbacks.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== toolbar-search: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== toolbar-search: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_toolbar_search.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_toolbar_search" -q
echo "== toolbar-search: running (headless) =="
out=$(ux_mac_run -t 30 "$work/test_toolbar_search")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== toolbar-search: FAIL =="; exit 1; }
echo "== toolbar-search: OK =="
