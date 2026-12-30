#!/bin/bash
# par-fixed-order.sh: under :goal(accuracy) a float + or * reduction combines
# its values in one documented order (each 256-item chunk by the
# stride-halving tree, the chunks by the same tree), so the CPU's threads
# give the same bits whatever their number. tests/driver/par-fixed-order/
# sums.xc is built by both drivers and run on the CPU with XC_PAR_THREADS=1,
# 3, 7 and 16: every run prints the same bits, and its first sum is the one
# computed by hand in that order.
#
#   bash tests/driver/par-fixed-order.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    if ! perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -o "$W/sums" tests/driver/par-fixed-order/sums.xc > "$W/build" 2>&1; then
        echo "FAIL par-fixed-order: $C does not build sums.xc"; cat "$W/build"; fail=1; continue
    fi
    first=""
    for t in 1 3 7 16; do
        # Bounded: a loop that never ends fails the test instead of running on
        # (perl's alarm: the Macs have no timeout).
        XC_PAR=cpu XC_PAR_THREADS=$t perl -e 'alarm 120; exec @ARGV' "$W/sums" > "$W/out.$t" 2>&1
        rc=$?
        if [ $rc != 0 ]; then
            echo "FAIL par-fixed-order: $C at $t threads: exit $rc$( [ $rc = 142 ] && echo ', still running after 120 s')"; fail=1; continue
        fi
        grep -q "the same$" "$W/out.$t" || { echo "FAIL par-fixed-order: $C at $t threads: not the documented order"; cat "$W/out.$t"; fail=1; }
        if [ -z "$first" ]; then first=$t
        elif ! cmp -s "$W/out.$first" "$W/out.$t"; then
            echo "FAIL par-fixed-order: $C: $first threads and $t threads differ"; diff "$W/out.$first" "$W/out.$t"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "par-fixed-order: ok"
exit $fail
