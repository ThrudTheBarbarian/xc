#!/bin/sh
# run_appkit_choicesheet.sh — UXChoiceSheet on macOS (an NSMenu at the anchor; test_appkit_choicesheet.xc).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
case "$(uname)" in Darwin) ;; *) echo "== appkit-choicesheet: skipped (not macOS) =="; exit 0 ;; esac

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

echo "== appkit-choicesheet: compiling the ObjC shim + the menu smoke test for arm64 =="
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_appkit_choicesheet.xc" \
    -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_appkit_choicesheet" -q

echo "== appkit-choicesheet: building an NSMenu from the neutral model =="
got=$(ux_mac_run -t 15 "$work/test_appkit_choicesheet" 2>/dev/null)
printf '%s\n' "$got"

if printf '%s\n' "$got" | grep -q '^PASS'; then
    echo "== appkit-choicesheet: OK =="
else
    echo "== appkit-choicesheet: FAIL =="
    exit 1
fi
