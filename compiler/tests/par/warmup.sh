#!/bin/bash
# warmup.sh — the GPU opened in the background from main's start (#230).
# main calls Par.warmUp, which opens the device on a thread of its own when
# the run will use a GPU (XC_PAR=gpu here); a block that comes before the
# device is open waits for it, so its device and results are those of any
# other run. tests/fixtures/par_warmup.xc, built by both compilers:
#   - XC_PAR=gpu: the report says the device was opened in the background;
#   - XC_PAR_WARMUP=0, or XC_PAR=cpu: it is not;
#   - 20 runs under XC_PAR=gpu give the same bits for a :goal(speed) result;
#   - XC_PAR_WARMUP_LATE=1 (run on the CPU while the device opens) still
#     gives the right answer.
# Every run prints the expected sum.
#
#   bash tests/par/warmup.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/fixtures/par_warmup.xc
WANT=$(cat tests/fixtures/par_warmup.expected.out)
fail=0
run() {  # label, env..., then: the program's output in $W/o, its report in $W/e
    local l=$1; shift
    mkdir -p "$W/st"
    env "$@" XCC_SETTINGS_DIR="$W/st" XC_PAR_REPORT=1 "$W/p" bits > "$W/o" 2> "$W/e"
    grep -v '^par:' "$W/o" | head -1 | grep -qxF "$WANT" || { echo "FAIL warmup ($C, $l): '$(grep -v '^par:' "$W/o" | head -1)'"; fail=1; }
}
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -H . -o "$W/p" "$F" > "$W/b" 2>&1 || { echo "FAIL warmup ($C): no build: $(head -c 300 "$W/b")"; fail=1; continue; }
    run gpu XC_PAR=gpu
    grep -q 'in the background' "$W/o" "$W/e" || { echo "FAIL warmup ($C): XC_PAR=gpu did not open the device in the background"; fail=1; }
    run off XC_PAR=gpu XC_PAR_WARMUP=0
    grep -q 'in the background' "$W/o" "$W/e" && { echo "FAIL warmup ($C): XC_PAR_WARMUP=0 still opened the device in the background"; fail=1; }
    run cpu XC_PAR=cpu
    grep -q 'in the background' "$W/o" "$W/e" && { echo "FAIL warmup ($C): XC_PAR=cpu opened a GPU"; fail=1; }
    run late XC_PAR=gpu XC_PAR_WARMUP_LATE=1
    first=""
    for i in $(seq 1 20); do
        run "run $i" XC_PAR=gpu
        b=$(grep '^bits ' "$W/o")
        [ -z "$first" ] && first=$b
        [ "$b" = "$first" ] || { echo "FAIL warmup ($C): run $i gives '$b', the first gave '$first'"; fail=1; break; }
    done
done
[ $fail = 0 ] && echo "--- warmup: ok ---"
exit $fail
