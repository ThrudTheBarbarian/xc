#!/bin/sh
# run_choicesheet.sh -- UXChoiceSheet's shared layer with no screen (test_choicesheet.xc), natively.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xcc=${XCC:-xcc}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
"$xcc" -I "$here" "$here/test_choicesheet.xc" -o "$work/t" -q
out=$("$work/t")
printf '%s\n' "$out" | grep -E '^(  FAIL|PASS|FAIL)'
printf '%s\n' "$out" | grep -q '^PASS' || { echo "== choicesheet: FAIL =="; exit 1; }
# the answers with stand-in drivers (a phone's sheet, a desktop's menu), over the AppKit driver: no window
if [ "$(uname)" = Darwin ]; then
    cc -fobjc-arc -fno-objc-msgsend-selector-stubs -dynamiclib -install_name "$work/libUXAppKit.dylib" "$here/libUXAppKit.m" \
        -framework Cocoa -framework OpenGL -o "$work/libUXAppKit.dylib"
    "$xcc" -A arm64 -I "$here" "$here/test_choicesheet_rules.xc" -Xlinker "$work/libUXAppKit.dylib" -framework Cocoa -framework OpenGL \
        -o "$work/r" -q
    out=$("$work/r")
    printf '%s\n' "$out" | grep -E '^(FAIL|PASS)'
    printf '%s\n' "$out" | grep -q '^PASS' || { echo "== choicesheet: FAIL (answers) =="; exit 1; }
fi
echo "== choicesheet: OK =="
