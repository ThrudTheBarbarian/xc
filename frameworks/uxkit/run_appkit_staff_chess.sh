#!/bin/sh
# run_appkit_staff_chess.sh -- UXStaffView and UXChessBoardView on AppKit (test_appkit_staff_chess.xc):
# drawn, read by a screen reader, and the board moved with two clicks.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-staff-chess: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
echo "== appkit-staff-chess: building the shim + the test =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_staff_chess.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_staff_chess" -q

echo "== appkit-staff-chess: running =="
got=$(ux_mac_run -t 15 "$work/test_appkit_staff_chess" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' || { echo "== appkit-staff-chess: FAIL =="; exit 1; }
echo "== appkit-staff-chess: OK =="
