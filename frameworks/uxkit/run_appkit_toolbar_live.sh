#!/bin/sh
# run_appkit_toolbar_live.sh -- the `appkit-toolbar-live` gate: an inline UXToolbar in a live window answers real
# clicks (its items fire on the release, which only trackMouse delivers), and its customisation sheet, kept by the
# toolbar, answers real clicks on Reset and Done.  Real NSEvents, posted.  Opens a live window briefly.  macOS only.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-toolbar-live: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib" 2>/dev/null
"$xcc" -A arm64 -I "$here" "$here/test_appkit_toolbar_live.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_toolbar_live" -q
out=$(ux_mac_run -t 30 "$work/test_appkit_toolbar_live") || true
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== appkit-toolbar-live: FAILED =="; exit 1; }
echo "== appkit-toolbar-live: OK =="
