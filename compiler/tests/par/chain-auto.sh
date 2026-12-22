#!/bin/bash
# chain-auto.sh — auto places a chain as one unit, by its first block (#862):
# tests/fixtures/par_chain_loop.xc under XC_PAR=auto, from an empty settings
# store. Each chain's first block times the whole chain (its own run and the
# runs after it, up to its next run or the chain's end) on each device; the
# blocks after it run where it runs and are not measured on their own. Then
# a second run, placed from what the first learned. The output is the
# fixture's both times. Skipped where no GPU runs a block.
#
#   bash tests/par/chain-auto.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
F=tests/fixtures/par_chain_loop
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL chain-auto: $*"; fail=1; }
"$XC" -q -O2 -H . -o "$W/p" $F.xc > "$W/b" 2>&1 || { FAIL "does not build"; head -3 "$W/b"; exit 1; }
mkdir -p "$W/st"
XCC_SETTINGS_DIR="$W/st" XC_PAR=auto XC_PAR_REPORT=1 "$W/p" > "$W/r1" 2>&1
grep -q 'items on the GPU' "$W/r1" || { echo "--- chain-auto: skipped (no GPU ran a block) ---"; exit 0; }
XCC_SETTINGS_DIR="$W/st" XC_PAR=auto XC_PAR_REPORT=1 "$W/p" > "$W/r2" 2>&1
for r in r1 r2; do
    grep -v '^par:' "$W/$r" | cmp -s - $F.expected.out || { FAIL "$r: output differs"; grep -v '^par:' "$W/$r" | diff - $F.expected.out | head -4; }
done
# The chains' first blocks time the chain: every one of the three.
for h in linkStep readStep condStep; do
    grep -q "^par: $h: auto times the chain it leads: " "$W/r1" || FAIL "$h does not time its chain"
done
# The blocks after them follow, and none is measured or learned on its own.
grep -qE '^par: (linkBack|readBack|condBack): follows ' "$W/r1" || FAIL "no block follows its chain's first"
grep -E '^par: (linkBack|readBack|condBack): (auto picks|learned)' "$W/r1" "$W/r2" | head -3 | grep . && FAIL "a block after a chain's first was placed on its own"
# Each follower runs where its line says (the head's device): its runs on
# the CPU come after a line saying the CPU, and every line saying the GPU has
# a GPU run of the block (a GPU run that is not waited for reports later,
# after the next line).
awk '
/: follows [A-Za-z]+, the first block of its chain, onto the / {
    b = $2; sub(":", "", b); w[b] = ($0 ~ /onto the GPU/) ? "G" : "C"; if (w[b] == "G") gf[b]++; next
}
/^par: [A-Za-z]+: [0-9]+ items on (the CPU|one CPU thread)/ {
    b = $2; sub(":", "", b); if (b in w) { n++; if (w[b] != "C") { bad++; print "  " $0 } }
}
/^par: [A-Za-z]+: [0-9]+ items on the GPU/ { b = $2; sub(":", "", b); if (b in w) { n++; gr[b]++ } }
END {
    for (b in gf) if (gr[b] < gf[b]) { bad++; print "  " b ": " gf[b] " lines say the GPU, " gr[b] + 0 " GPU runs" }
    print n + 0, bad + 0 > "/dev/stderr"
}' "$W/r1" 2> "$W/n" > "$W/bad"
read -r n bad < "$W/n"
[ "$n" -gt 0 ] && [ "$bad" = 0 ] || { FAIL "$bad of $n follower runs ran where their chain's first did not"; head -3 "$W/bad"; }
[ $fail = 0 ] && echo "--- chain-auto: pass ($n follower runs followed) ---" || echo "--- chain-auto: FAIL ---"
exit $fail
