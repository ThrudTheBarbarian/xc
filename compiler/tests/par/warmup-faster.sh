#!/bin/bash
# warmup-faster.sh — a block auto would send to the GPU, coming while the GPU
# is still opening in the background, runs on the CPU when the CPU finishes
# it before the GPU would be open (#230): from this GPU's opening time and
# the block's CPU rate, both kept in the settings. Only a block whose result
# is the same bits on either device (no reductions, not built for speed).
# A small block and an accuracy-goal large one run until auto has learned;
# after that every run must say, for the large block, either that it waited
# for the GPU or that it ran on the CPU before the GPU would open (which one
# depends on this machine), keep the opening time and CPU rate it judged
# by, print the CPU's values and exit cleanly.
# A host without a GPU never opens one in the background: nothing to check.
#
#   bash tests/par/warmup-faster.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ -x "$XC" ] || { echo "warmup-faster: no compiler at $XC"; exit 2; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
sed -n '/^cat > "$W\/t.xc" <<.XC.$/,/^XC$/p' tests/par/warmup-cpu.sh | sed '1d;$d' > "$W/t.xc"
[ -s "$W/t.xc" ] || { echo "FAIL warmup-faster: no program from warmup-cpu.sh"; exit 1; }
"$XC" -q -O2 -H . -o "$W/t" "$W/t.xc" > "$W/o" 2>&1 || { echo "FAIL warmup-faster: build"; head -3 "$W/o"; exit 1; }
want=$(XC_PAR=cpu "$W/t")
mkdir -p "$W/st"
fail=0; ran=0; waited=0; bg=0
for r in $(seq 1 16); do
    XCC_SETTINGS_DIR="$W/st" XC_PAR_REPORT=1 "$W/t" > "$W/r" 2>&1 || { echo "FAIL warmup-faster: run $r exits $?"; head -5 "$W/r"; fail=1; break; }
    grep -qE 'in the background|while the GPU opens|before the GPU would open|for the GPU to open' "$W/r" && bg=1
    got=$(grep -v '^par:' "$W/r")
    [ "$got" = "$want" ] || { echo "FAIL warmup-faster: run $r prints '$got'"; fail=1; break; }
    [ $r -le 10 ] && continue
    if grep -q 'par: large: runs on the CPU, which finishes before the GPU would open' "$W/r"; then
        ran=$((ran + 1))
    elif grep -q 'par: large: waited' "$W/r"; then
        waited=$((waited + 1))
    fi
done
if [ $bg = 0 ]; then
    echo "warmup-faster: no GPU opened in the background here, nothing to check"
    exit $fail
fi
[ $((ran + waited)) -gt 0 ] || { echo "FAIL warmup-faster: the large block neither waited nor ran on the CPU while the GPU opened"; fail=1; }
if [ $ran -gt 0 ]; then
    grep -rq 'par.open\.' "$W/st" && grep -rq 'par.cpurate\.' "$W/st" ||
        { echo "FAIL warmup-faster: it ran on the CPU without a kept opening time and CPU rate"; fail=1; }
fi
[ $fail = 0 ] && echo "--- warmup-faster: ok (large block on the CPU in $ran, waited in $waited of the last 6 runs) ---"
exit $fail
