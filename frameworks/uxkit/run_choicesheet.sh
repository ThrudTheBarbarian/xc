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
echo "== choicesheet: OK =="
