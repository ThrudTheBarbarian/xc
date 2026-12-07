#!/bin/sh
# run_sourcelist_drawn.sh -- UXOutlineView's source-list look as the toolkit draws it (AppKit headless,
# where no native outline is made): pixels read back, plus the model's badge/group/icon answers.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== sourcelist-drawn: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== sourcelist-drawn: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" \
    "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_sourcelist_drawn.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_sourcelist_drawn" -q
echo "== sourcelist-drawn: running (headless) =="
out=$(ux_mac_run -t 30 "$work/test_sourcelist_drawn")
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== sourcelist-drawn: FAIL =="; exit 1; }
echo "== sourcelist-drawn: OK =="
