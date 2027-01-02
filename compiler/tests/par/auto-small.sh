#!/bin/bash
# auto-small.sh — --par-style=auto keeps a nest of counted loops a loop when
# its trips multiply to a small constant (#1103), however its inner loops
# spell their bounds and steps: `j < (u32)16`, `j = j + (u32)1`, `j += 1`
# (#2235). Ed25519's 16 by 16 multiply, spelled that way, became a block on
# every call and verified 3.7 times slower. tests/par/auto-small/nests.xc
# holds such nests; each must be kept serial by the small rule, and the
# program's results must be the same.
#
#   bash tests/par/auto-small.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
XC_PAR_AUTO_TRACE=1 perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 --par-style=auto -H . -o "$W/nests" tests/par/auto-small/nests.xc \
    > "$W/trace" 2>&1 || { echo "FAIL auto-small: nests.xc does not build"; head -3 "$W/trace"; exit 1; }
for line in 8 10 13; do
    if ! grep -q "nests.xc:$line serial rule=small" "$W/trace"; then
        echo "FAIL auto-small: the nest at line $line is not kept serial by the small rule:"
        grep "nests.xc:$line " "$W/trace" | sed 's/^/    /'
        fail=1
    fi
done
out=$(perl -e 'alarm 120; exec @ARGV' "$W/nests")
[ "$out" = "1632 32" ] || { echo "FAIL auto-small: printed '$out', not '1632 32'"; fail=1; }
[ $fail = 0 ] && echo "auto-small: ok"
exit $fail
