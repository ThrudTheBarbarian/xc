#!/bin/bash
# tests/header/run.sh — c2xc --header against expected output: for each
# <name>.h here, the declarations (<name>.expected.xc) and the notes about
# what was left out (<name>.expected.notes) must match exactly.
cd "$(dirname "$0")" || exit 1
fails=0
for h in *.h; do
    n=${h%.h}
    out=$(mktemp -d)
    python3 ../../c2xc.py --header -o "$out/$n.xc" "$h" 2> "$out/$n.notes"
    if cmp -s "$out/$n.xc" "$n.expected.xc" && cmp -s "$out/$n.notes" "$n.expected.notes"; then
        echo "PASS $n"
    else
        echo "FAIL $n"; diff "$n.expected.xc" "$out/$n.xc"; diff "$n.expected.notes" "$out/$n.notes"; fails=$((fails+1))
    fi
done
[ $fails -eq 0 ] && echo "header: all pass" || { echo "header: $fails failing"; exit 1; }
