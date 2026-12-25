#!/bin/bash
# div-zero-order.sh — a par block on the CPU's threads that divides by zero in
# more than one place reports the trap a serial run of the block meets first,
# whatever the number of threads (#1923). Each block below divides by zero at
# two sites: one at a low item, one at items above it, which a lane may reach
# first. The report names the low item's site at 1, 2, 3, 4, 8 and 16 threads,
# on the block's first piece (lowtrap: item 0) and on a later one (midtrap:
# item N/3, so the calling thread's piece runs clean). Status 70 each time.
#
#   bash tests/par/div-zero-order.sh
set -u
export XC_PAR_REMOTE=none
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/par-dzo.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
# The divisor array: zero at `lo` (site A, the first division) and at every
# item from `hi` on (site B, the second). Items below `hi` take site B's
# division with a nonzero divisor, so only `lo` traps before it.
cat > "$W/dzo.xc" <<'EOF'
#import "Stdio.xc"
#import "Platform.xc"
#import "Par.xc"
#define N 1048576
i32 a[N]; i32 b[N]; i32 c[N];
i32 main(i32 argc, u8** argv)
{
    u32 lo = (u32)0;
    if (Platform.env(String.withCString("DZO_MID")).byteLength() > (u32)0)
        lo = (u32)(N / 3);
    u32 hi = lo + (u32)4096;
    for (u32 i = 0; i < N; i++) : serial { a[i] = (i32)i; b[i] = 1; c[i] = i >= hi ? 0 : 1; }
    b[lo] = 0;
    par dzo :device(cpu) { for (u32 i in 0..N) { a[i] = a[i] / b[i]; a[i] = a[i] / c[i]; } }
    Stdio.printf("not reached\n");
    return 0;
}
EOF
fail=0; ran=0
for cc in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$cc" ] || continue
    n=$(basename "$cc")
    if ! "$cc" -q -O2 -H . -o "$W/dzo" "$W/dzo.xc" > "$W/e" 2>&1; then
        echo "FAIL $n: does not build"; head -5 "$W/e"; fail=1; continue
    fi
    ran=1
    want='xcc: dzo.xc:14:68: integer division by zero'
    for mid in "" 1; do
        case=${mid:+midtrap}; case=${case:-lowtrap}
        bad=0
        for t in 1 2 3 4 8 16; do
            for rep in 1 2 3; do
                env ${mid:+DZO_MID=1} XC_PAR_THREADS=$t "$W/dzo" > "$W/out" 2>&1; rc=$?
                if [ $rc != 70 ] || ! grep -qxF "$want" "$W/out" || grep -q 'not reached' "$W/out"; then
                    echo "FAIL $n $case $t threads (run $rep): status $rc"; head -3 "$W/out" | sed 's/^/    /'; fail=1; bad=1
                    continue 2
                fi
            done
        done
        [ $bad = 0 ] && echo "PASS $n $case: the first site at 1-16 threads"
    done
done
[ $ran = 1 ] || { echo "div-zero-order: no compiler built here"; exit 1; }
exit $fail
