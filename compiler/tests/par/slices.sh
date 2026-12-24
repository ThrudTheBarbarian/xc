#!/bin/bash
# slices.sh — sliced device copies of arrays of structs (#146). The blocks in
# tests/par/slices/wide.xc use some fields of a 32-byte struct each: two
# 4-byte fields read, one written; a 2-byte and a 1-byte field read; a
# 1-byte field written. Run on the CPU, on the GPU in the plain form
# (XC_PAR_SLICE=0) and in the sliced one (XC_PAR_SLICE=1), the program must
# print the same, host writes between runs included; and with XC_PAR_REPORT
# the sliced runs must say they moved only those fields. Needs a GPU the host
# runs par blocks on (arm64 macOS; x86-64 Linux with a GPU); else skipped.
#
#   bash tests/par/slices.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
F=tests/par/slices/wide.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL slices: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 -H . -o "$W/wide" $F > "$W/b" 2>&1 || { FAIL "$C: does not build"; head -3 "$W/b"; continue; }
    want=$(XCC_SETTINGS_DIR="$W/s0" XC_PAR=cpu "$W/wide" 2>/dev/null)
    for v in 0 1; do
        XCC_SETTINGS_DIR="$W/s$v" XC_PAR=gpu XC_PAR_SLICE=$v XC_PAR_REPORT=1 "$W/wide" > "$W/o$v" 2>&1
        got=$(grep -v '^par: ' "$W/o$v")
        [ "$got" = "$want" ] || FAIL "$C: XC_PAR_SLICE=$v printed '$got', the CPU '$want'"
    done
    if ! grep -q "items on the GPU" "$W/o1"; then
        echo "slices: $C: no GPU ran the blocks here, the report not checked"; continue
    fi
    for line in "twofields: sliced: 8 bytes an element up, 4 back, of 32" \
                "narrowreads: sliced: 3 bytes an element up, 4 back, of 32" \
                "narrowwrite: sliced: 4 bytes an element up, 1 back, of 32"; do
        n=$(grep -c "^par: $line" "$W/o1")
        [ "$n" = 3 ] || FAIL "$C: '$line' $n times, not 3"
    done
    grep -q "sliced:" "$W/o0" && FAIL "$C: a sliced run under XC_PAR_SLICE=0"
done
[ $fail = 0 ] && echo "slices: ok"
exit $fail
