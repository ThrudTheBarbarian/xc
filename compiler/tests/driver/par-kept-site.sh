#!/bin/bash
# par-kept-site.sh — a loop --par-style=auto demotes runs as the loop it was,
# in a unit with par blocks from more than one file. The site asks
# Par.kept(n) with n its number among the unit's blocks, and par-check
# answers from the demoted block's own record of that number, not from the
# number that ends the class's name (its number within its file, #1795).
# Answered from the name, main.xc's loop (the unit's third block, its file's
# first) was kept as a serial block, which held the runtime for its whole run:
# every block inside it ran on the calling thread, unreported. The inner
# block must report its own runs, and the answer must be right.
#
#   bash tests/driver/par-kept-site.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/par-kept-site
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL par-kept-site: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 --no-runtime-lib -H . -I $D -o "$W/k" $D/main.xc > "$W/b" 2>&1 || { FAIL "$C: does not build"; head -3 "$W/b"; continue; }
    XCC_SETTINGS_DIR="$W/set" XC_PAR=cpu XC_PAR_REPORT=1 "$W/k" > "$W/out" 2>&1
    n=$(grep -c "^par: inner: 100000 items on the CPU" "$W/out")
    [ "$n" = 3 ] || { FAIL "$C: the inner block reported $n runs of 3"; grep "^par: " "$W/out" | head -5; }
    s=$(grep -v "^par: " "$W/out")
    [ "$s" = "6 1.5" ] || FAIL "$C: printed '$s'"
done
[ $fail = 0 ] && echo "par-kept-site: ok"
exit $fail
