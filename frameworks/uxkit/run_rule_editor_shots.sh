#!/bin/sh
# run_rule_editor_shots.sh — UXRuleEditor's two layouts as pictures on AppKit (test_rule_editor_shots.xc):
# the same rule at 340 (each line in two rows) and 900 (one row a line), written to rules-340.png and
# rules-900.png in the directory given (default: here) for a person to look at.  Runs where the other
# AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST).
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh"
xcc=${XCC:-xcc}
out=${1:-$here}
case "$(uname)" in Darwin) ;; *) echo "== rule-editor-shots: skipped (not macOS) =="; exit 0 ;; esac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name @rpath/libUXAppKit.dylib "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
"$xcc" -A arm64 -I "$here" "$here/test_rule_editor_shots.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_rule_editor_shots" -q
res=$(cd "$work" && ux_mac_run -t 90 "$work/test_rule_editor_shots" 2>&1) || true
printf '%s\n' "$res"
cp "$work"/rules-*.png "$out/" 2>/dev/null || true
printf '%s\n' "$res" | grep -q '^PASS' && echo "== rule-editor-shots: OK ($out/rules-340.png, rules-900.png) ==" || { echo "== rule-editor-shots: FAILED =="; exit 1; }
