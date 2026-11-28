#!/bin/bash
# tensor-resident.sh — tensors written and read through different views,
# alternately on a GPU and the CPU, in every residency mode: outputs copied
# back after each run (XC_PAR_RESIDENT=0), kept on the device until the host
# touches them (1), and learned per block (the default). A stale copy on
# either side changes an answer. Each run must print the fixture's expected
# output; a machine with no GPU runs every block on the CPU and passes.
#
#   bash tests/par/tensor-resident.sh
#   XC=path/to/xcc ARCH=x86_64 bash tests/par/tensor-resident.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 2
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
ARCH=${ARCH:-}
W=$(mktemp -d "${TMPDIR:-/tmp}/tensor-resident.XXXXXX"); trap 'rm -rf "${W:?}"' EXIT
fail=0
for name in par_tensor_resident tensor_expr_gpu; do
    if ! "$XC" -q -H . ${ARCH:+-A "$ARCH"} -o "$W/$name" "tests/fixtures/$name.xc" > "$W/$name.err" 2>&1; then
        echo "FAIL $name: does not build"; head -5 "$W/$name.err"; fail=1; continue
    fi
    for mode in 0 1 default; do
        for dev in gpu auto; do
            if [ "$mode" = default ]; then
                XC_PAR=$dev timeout 120 "$W/$name" > "$W/out" 2>&1
            else
                XC_PAR=$dev XC_PAR_RESIDENT=$mode timeout 120 "$W/$name" > "$W/out" 2>&1
            fi
            if ! cmp -s "$W/out" "tests/fixtures/$name.expected.out"; then
                echo "FAIL $name XC_PAR=$dev XC_PAR_RESIDENT=$mode:"; head -5 "$W/out"; fail=1
            fi
        done
    done
done
[ $fail -eq 0 ] && echo "tensor-resident: ok"
exit $fail
