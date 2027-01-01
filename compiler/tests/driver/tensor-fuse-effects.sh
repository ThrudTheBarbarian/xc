#!/bin/bash
# #2207: fusing a tensor temporary into its reader must not move its
# operands' reads across a call: one in the reader's target (a function in
# its base, a getter in its chain) or an operator of a class's own in a
# statement between the two. Each case prints the same at -O0 and -O2.
cd "$(dirname "$0")/../.."
XCC=${XCC:-bin/osx/xcc}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
for c in tests/driver/tensor-fuse-effects/case*.xc; do
    n=$(basename "$c" .xc)
    for o in 0 2; do
        if ! "$XCC" -q -O$o -H . -o "$T/$n-$o" "$c" > "$T/$n-$o.log" 2>&1; then
            echo "FAIL $n: -O$o did not build"; sed 's/^/    /' "$T/$n-$o.log" | head -5; fail=1; continue 2
        fi
        "$T/$n-$o" > "$T/$n-$o.out" 2>&1
    done
    if cmp -s "$T/$n-0.out" "$T/$n-2.out"; then
        echo "PASS $n: $(cat "$T/$n-0.out")"
    else
        echo "FAIL $n: -O0 $(cat "$T/$n-0.out") but -O2 $(cat "$T/$n-2.out")"; fail=1
    fi
done
exit $fail
