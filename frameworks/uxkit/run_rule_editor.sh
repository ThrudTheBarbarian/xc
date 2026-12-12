#!/bin/sh
# run_rule_editor.sh — UXRule and UXRuleEditor (test_rule_editor.xc): the rule's JSON, what is valid,
# and the editor driven through its own controls.  On macOS with the AppKit driver in capture mode (no
# window shown), run where the other AppKit gates run (ux_mac_run: here, or on UX_MAC_GUI_HOST), and on
# win64 under Wine and wasm32 under node when they are present.  The same test elsewhere:
# sh run_gtk_linux.sh test_rule_editor, run_ios_rule_editor.sh, run_android_rule_editor.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
. "$here/tools/mac_run.sh" # ux_mac_run: here, or on UX_MAC_GUI_HOST
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
if [ "$(uname)" = Darwin ]; then
  cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
  "$xcc" -A arm64 -I "$here" "$here/test_rule_editor.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL -o "$work/test_rule_editor" -q
  out=$(ux_mac_run -t 60 "$work/test_rule_editor" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== rule-editor (AppKit): OK ==" || { echo "== rule-editor (AppKit): FAILED =="; fail=1; }
else
  echo "== rule-editor (AppKit): skipped (not macOS) =="
fi
if command -v wine >/dev/null 2>&1; then
  "$xcc" -A win64 -I "$here" -o "$work/test_rule_editor.exe" "$here/test_rule_editor.xc" -q
  out=$(WINEDLLOVERRIDES="winedbg.exe=d${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}" timeout 120 wine "$work/test_rule_editor.exe" 2>/dev/null) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== rule-editor (Win32, Wine): OK ==" || { echo "== rule-editor (Win32, Wine): FAILED =="; fail=1; }
else
  echo "== rule-editor (Win32): skipped (no wine) =="
fi
if command -v node >/dev/null 2>&1; then
  "$xcc" -A wasm32 -I "$here" -o "$work/test_rule_editor" "$here/test_rule_editor.xc" -q
  out=$(node --require "$here/ux_web_node.js" "$work/test_rule_editor.js" 2>&1) || true
  printf '%s\n' "$out"
  printf '%s\n' "$out" | grep -q '^PASS' && echo "== rule-editor (web, node): OK ==" || { echo "== rule-editor (web, node): FAILED =="; fail=1; }
else
  echo "== rule-editor (web): skipped (no node) =="
fi
exit $fail
