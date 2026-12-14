#!/bin/sh
# run_appkit_format_panels.sh -- Show Fonts and Show Colours on AppKit (test_appkit_format_panels.xc):
# the shared NSFontPanel and NSColorPanel stay open, follow the selection across two text views, and
# apply their changes to it live.  Real window; run where the other AppKit gates run (ux_mac_run).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-format-panels: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -framework AVFoundation -framework CoreMedia -framework CoreVideo -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_format_panels.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -framework AVFoundation -o "$work/test_appkit_format_panels" -q
got=$(ux_mac_run -t 60 "$work/test_appkit_format_panels" 2>/dev/null) || true
printf '%s\n' "$got"
printf '%s\n' "$got" | grep -q '^PASS' && echo "== appkit-format-panels: OK ==" || { echo "== appkit-format-panels: FAIL =="; exit 1; }
