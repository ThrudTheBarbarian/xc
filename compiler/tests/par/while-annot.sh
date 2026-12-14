#!/bin/bash
# while-annot.sh — loop annotations on while loops (#1524). In
# tests/par/while-annot/loops.xc, --par-style=auto wraps the counted while
# W1, leaves W2 (`: serial`) and W3 (`:goal(speed)`) as loops, and the build
# prints what the serial build prints. `: unroll` on a while is refused with
# a message, not a parse error.
#
#   XC=bin/osx/xcc-xc bash tests/par/while-annot.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
SRC=tests/par/while-annot/loops.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
XC_PAR_AUTO_TRACE=1 "$XC" -O2 -H . -o "$W/auto" "$SRC" > "$W/auto.log" 2>&1 || { echo "FAIL while-annot: does not build"; head -3 "$W/auto.log"; exit 1; }
rule() { grep -oE "loops.xc:$(grep -n "// $1\$" "$SRC" | cut -d: -f1) [a-z]+ rule=[a-z-]+" "$W/auto.log" | head -1 | sed 's/^[^ ]* //'; }
[ "$(rule W1)" = "lifted rule=block" ] || { echo "FAIL while-annot: W1 was not wrapped: $(rule W1)"; fail=1; }
[ "$(rule W2)" = "serial rule=serial" ] || { echo "FAIL while-annot: W2 (: serial): $(rule W2)"; fail=1; }
[ "$(rule W3)" = "serial rule=annotated" ] || { echo "FAIL while-annot: W3 (:goal(speed)): $(rule W3)"; fail=1; }
# The reference: W1 marked `: serial` too.
sed 's|while (i < gN)  |while (i < gN) : serial|' "$SRC" > "$W/plain.xc"
"$XC" -q -O2 -H . -o "$W/plain" "$W/plain.xc" > "$W/plain.log" 2>&1 || { echo "FAIL while-annot: the serial copy fails"; head -3 "$W/plain.log"; exit 1; }
got=$(XC_PAR=threads "$W/auto"); want=$("$W/plain")
[ "$got" = "$want" ] || { echo "FAIL while-annot: '$got', not '$want'"; fail=1; }
# `: unroll` needs an index range.
sed 's|while (j < gN) : serial |while (j < gN) : unroll |' "$SRC" > "$W/unroll.xc"
if "$XC" -q -O2 -H . -o "$W/unroll" "$W/unroll.xc" > "$W/unroll.log" 2>&1; then
    echo "FAIL while-annot: ': unroll' on a while was accepted"; fail=1
else
    grep -q "':unroll' applies to a 'for' loop: a 'while' loop has no index range to unroll" "$W/unroll.log" \
        || { echo "FAIL while-annot: ': unroll' on a while gave:"; head -3 "$W/unroll.log"; fail=1; }
fi
[ $fail = 0 ] && echo "--- while-annot: pass ---" || echo "--- while-annot: FAIL ---"
exit $fail
