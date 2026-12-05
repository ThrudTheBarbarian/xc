#!/bin/bash
# small-rate.sh — a block auto keeps on the CPU that only ever runs at a size
# far past its first small-run bound, where one thread is still faster than
# waking the others, takes the small path once a timed trial shows it
# (#962). The block learns at 4M items, then runs 20000 times at 131072:
# auto's time a call must stay within three times one thread's (all the
# CPU's threads took five to six times as long on an M4 Max). Timing is
# loose on purpose; a machine with fewer than 4 threads, or one where a call
# takes under 3 us on one thread, says so and passes.
#
#   bash tests/par/small-rate.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
[ -x "$XC" ] || { echo "small-rate: no compiler at $XC"; exit 2; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/t.xc" <<'XC'
#import "Stdio.xc"
#import "Par.xc"
f32 a[4194304];
f32 b[4194304];
void map(u32 n)
    {
    par p
        {
        for (u32 i in 0..n)
            a[i] = b[i] * 1.5 + 2.0;
        }
    }
i32 main(void)
    {
    for (u32 i in 0..4194304) : serial b[i] = (f32)(i % 977);
    for (u32 r in 0..3) : serial map((u32)4194304);
    i64 t0 = ParDevice.nowUs();
    for (u32 r in 0..20000) : serial map((u32)131072);
    i64 t = ParDevice.nowUs() - t0;
    Stdio.printf("%ld %f\n", t / (i64)20, (f64)a[100]);
    return 0;
    }
XC
"$XC" -q -O2 -H . -o "$W/t" "$W/t.xc" > "$W/o" 2>&1 || { echo "FAIL small-rate: build"; head -3 "$W/o"; exit 1; }
threads=$( (sysctl -n hw.ncpu 2>/dev/null || nproc) | head -1)
[ "${threads:-1}" -ge 4 ] || { echo "small-rate: $threads threads here, nothing to check"; exit 0; }
one=$(XC_PAR=cpu XC_PAR_THREADS=1 "$W/t" | cut -d' ' -f1)
mkdir -p "$W/st"
for r in 1 2 3 4 5; do XCC_SETTINGS_DIR="$W/st" XC_PAR=cpu "$W/t" > /dev/null; done
auto=$(XCC_SETTINGS_DIR="$W/st" XC_PAR=cpu "$W/t" | cut -d' ' -f1)
# Both in nanoseconds a call (the program prints microseconds over 20000 calls x 1000).
[ "${one:-0}" -ge 3000 ] || { echo "small-rate: a call takes ${one} ns on one thread, too quick to judge"; exit 0; }
if [ "$auto" -gt $((one * 3)) ]; then
    echo "FAIL small-rate: $auto ns a call, against $one on one thread"; exit 1
fi
echo "--- small-rate: ok ($auto ns a call, $one on one thread) ---"
