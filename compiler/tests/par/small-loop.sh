#!/bin/bash
# small-loop.sh — a block --par-style=auto lifts from a short outer loop whose
# items run an inner loop, called many times (#1103). Its items loop, so the
# compiler gives it no small-run bound, and on a host with no GPU kernel for it
# the device choice was skipped, so every run woke the CPU's lanes: X25519's
# field multiply ran ~1000x slower than as a loop on x86-64. The run on the
# lanes now marks its size, and one timed run on the calling thread keeps the
# small path when it is the faster. So --par-style=auto must run within a few
# times --par-style=cpu (the threads alone) and give the same answer.
#
#   [XC=bin/osx/xcc-xc] bash tests/par/small-loop.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/t.xc" <<'XC'
#import "Stdio.xc"
i64 t[32];
i64 a[16];
i64 b[16];
// The inner bound is a run-time value, so the nest is not one auto keeps a
// loop for its constant size: the outer loop becomes the block.
void mul(i32 m)
    {
    for (i32 k = 0; k < 32; k++) t[k] = (i64)0;
    for (i32 i = 0; i < 16; i++)
        for (i32 j = 0; j < m; j++)
            t[i + j] = t[i + j] + a[i] * b[j];
    for (i32 k = 0; k < 16; k++) a[k] = (t[k] + t[k + 16]) & (i64)65535;
    }
i32 main(i32 argc, u8** argv)
    {
    for (i32 k = 0; k < 16; k++) { a[k] = (i64)(k + 3); b[k] = (i64)(2 * k + 1); }
    for (i32 r = 0; r < 20000; r++)
        mul(15 + argc);
    i64 s = (i64)0;
    for (i32 k = 0; k < 16; k++) s = s + a[k];
    Stdio.printf("%ld\n", s);
    return 0;
    }
XC
fail=0
for s in auto cpu; do
    "$XC" -q -O2 --par-style=$s -H . -o "$W/t.$s" "$W/t.xc" > "$W/b.$s" 2>&1 || { echo "FAIL small-loop: --par-style=$s does not build"; head -3 "$W/b.$s"; exit 1; }
done
"$XC" -q -O2 --par-style=auto -Wpar-auto -H . -o "$W/t.w" "$W/t.xc" 2> "$W/w" > /dev/null
grep -q "became a 'par' block" "$W/w" || { echo "FAIL small-loop: auto made no block of the nest (nothing to check)"; fail=1; }
# One run, in ms, with a settings directory of its own: every run is a first
# run, so auto makes its trial each time, as a one-shot program does.
run1() { local d t0 t1; d=$(mktemp -d "$W/s.XXXX"); t0=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000'); XCC_SETTINGS_DIR=$d "$W/t.$1" > "$W/o.$1"; t1=$(perl -MTime::HiRes=time -e 'printf "%d", time*1000'); echo $((t1 - t0)); }
# Best of seven each, the runs interleaved (auto, cpu, auto, ...) after one
# untimed run of each, so a burst of load on a shared gate host falls on both
# styles alike rather than on whichever ran in it.
measure() {
    a=""; c=""
    run1 auto > /dev/null; run1 cpu > /dev/null
    for r in 1 2 3 4 5 6 7; do
        e=$(run1 auto); { [ -z "$a" ] || [ "$e" -lt "$a" ]; } && a=$e
        e=$(run1 cpu);  { [ -z "$c" ] || [ "$e" -lt "$c" ]; } && c=$e
    done
}
# Within six times the threads alone plus 150 ms (process and pool start):
# the bug this guards took ~100 times as long, and a size stuck on the lanes
# after one unlucky trial retries (noteFastLanes). A miss is measured once
# more before it fails: a real regression misses both rounds.
within() { [ "$a" -le $((c * 6 + 150)) ]; }
measure
cmp -s "$W/o.auto" "$W/o.cpu" || { echo "FAIL small-loop: auto and cpu answers differ"; fail=1; }
if ! within; then
    first="auto ${a} ms, cpu ${c} ms"
    measure
    within || { echo "FAIL small-loop: auto took ${a} ms, cpu ${c} ms (first round: $first)"; fail=1; }
fi
[ $fail = 0 ] && echo "small-loop: ok (auto ${a} ms, cpu ${c} ms)"
exit $fail
