#!/bin/bash
# tensor-fuse.sh — a tensor temporary fused into the statement that reads it
# (XTSemanticAnalyzer+TensorExpr.m, tensorAnalyzeBlock). Each case in
# tests/driver/tensor-fuse/ is built at -O2 and at -O0 by both drivers and run
# on the CPU (XC_PAR=cpu) with XC_PAR_REPORT=1:
#   - the -O2 build runs the number of tensor kernels expected.txt gives (one
#     where the temporary fuses: its kernel never runs and its tensor is
#     never made; two where a rule refuses), and names each by file:line;
#   - -O0, where nothing fuses, runs two for pos-basic;
#   - both builds print the same, bit for bit.
#   bash tests/driver/tensor-fuse.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
D=tests/driver/tensor-fuse
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
kernels() { grep -c 'par: tensor.* items on the ' "$1"; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    while read -r name want; do
        for o in O2 O0; do
            if ! "$XC" -q -$o -H . -o "$W/$name-$o" "$D/$name.xc" > "$W/build" 2>&1; then
                echo "FAIL tensor-fuse: $C -$o does not build $name.xc"; cat "$W/build"; fail=1; continue 2
            fi
            # The report's lines (par: ...) apart from what the program prints.
            XC_PAR=cpu XC_PAR_REPORT=1 "$W/$name-$o" > "$W/$name-$o.all" 2>&1
            grep '^par: ' "$W/$name-$o.all" > "$W/$name-$o.rep"
            grep -v '^par: ' "$W/$name-$o.all" > "$W/$name-$o.out"
        done
        got=$(kernels "$W/$name-O2.rep")
        [ "$got" = "$want" ] || { echo "FAIL tensor-fuse: $C $name: $got kernels at -O2, want $want"; sed 's/^/    /' "$W/$name-O2.rep"; fail=1; }
        cmp -s "$W/$name-O2.out" "$W/$name-O0.out" ||
            { echo "FAIL tensor-fuse: $C $name: -O2 prints $(cat "$W/$name-O2.out"), -O0 $(cat "$W/$name-O0.out")"; fail=1; }
        grep -q "par: tensor $name.xc:[0-9]" "$W/$name-O2.rep" ||
            { echo "FAIL tensor-fuse: $C $name: the report does not name the kernel by file:line"; sed 's/^/    /' "$W/$name-O2.rep"; fail=1; }
    done < $D/expected.txt
    got=$(kernels "$W/pos-basic-O0.rep")
    [ "$got" = 2 ] || { echo "FAIL tensor-fuse: $C pos-basic: $got kernels at -O0, want 2 (f: nothing fuses)"; fail=1; }
done
[ $fail = 0 ] && echo "tensor-fuse: ok"
exit $fail
