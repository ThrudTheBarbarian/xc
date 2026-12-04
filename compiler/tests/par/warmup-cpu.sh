#!/bin/bash
# warmup-cpu.sh — a block that comes while the GPU is still opening in the
# background starts on the CPU at once when auto's learned choice for its
# size is the CPU anyway (#230): it does not wait for a device it would not
# use. A small block runs first and a large one after it; once auto has
# learned (the large block on the GPU, the small on the CPU), each run's
# report must say the small block ran on the CPU while the GPU opened, and
# no later run may say it waited. Every run prints the expected values.
# A host without a GPU never opens one in the background: nothing to check.
#
#   bash tests/par/warmup-cpu.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ -x "$XC" ] || { echo "warmup-cpu: no compiler at $XC"; exit 2; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/t.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
f32 a[1000];
f32 big[4194304];
i32 main(void)
{
    par small
    {
        for (u32 i in 0..1000)
            a[i] = (f32)i * 2.0;
    }
    Stdio.printf("small %f\n", (f64)a[7]);
    par large :goal(accuracy)
    {
        for (u32 i in 0..4194304)
            {
            f32 x = (f32)(i % 1000) * 0.001;
            for (u32 k in 0..64)
                x = x * 0.999 + 0.0001;
            big[i] = x;
            }
    }
    Stdio.printf("large %f\n", (f64)big[12345]);
    return 0;
}
XC
"$XC" -q -O2 -H . -o "$W/t" "$W/t.xc" > "$W/o" 2>&1 || { echo "FAIL warmup-cpu: build"; head -3 "$W/o"; exit 1; }
want=$(XC_PAR=cpu "$W/t")
mkdir -p "$W/st"
fail=0; started=0; waited_after=0; bg=0
for r in $(seq 1 16); do
    XCC_SETTINGS_DIR="$W/st" XC_PAR_REPORT=1 "$W/t" > "$W/r" 2>&1 || { echo "FAIL warmup-cpu: run $r failed"; head -5 "$W/r"; fail=1; break; }
    grep -qE 'in the background|while the GPU opens|before the GPU would open|for the GPU to open' "$W/r" && bg=1
    got=$(grep -v '^par:' "$W/r")
    [ "$got" = "$want" ] || { echo "FAIL warmup-cpu: run $r prints '$got'"; fail=1; break; }
    if grep -q 'par: small: runs on the CPU while the GPU opens' "$W/r"; then
        started=$((started + 1))
    elif [ $started -gt 0 ] && grep -q 'par: small: waited' "$W/r"; then
        waited_after=1
    fi
done
if [ $bg = 0 ]; then
    echo "warmup-cpu: no GPU opened in the background here, nothing to check"
    exit $fail
fi
[ $started -gt 0 ] || { echo "FAIL warmup-cpu: the small block never started on the CPU while the GPU opened"; fail=1; }
[ $waited_after = 0 ] || { echo "FAIL warmup-cpu: the small block waited for the GPU after it had learned the CPU"; fail=1; }
[ $fail = 0 ] && echo "--- warmup-cpu: ok (started on the CPU in $started of 16 runs) ---"
exit $fail
