#!/bin/bash
# rows-grid.sh — a row block whose item is one inner loop of independent
# elements gets a GPU kernel over its rows' elements, one GPU thread each
# (#16 step 2, header word xgrid=K), while a nest carrying a value along its
# inner loop (a running hash) keeps the row kernel; the CPU keeps the row form
# for both. Built with --par-style=auto: only the triangle's kernel says xgrid=, and
# the answers are the one-thread CPU run's on the CPU's threads and, where
# there is a GPU, on it (Metal on a Mac; elsewhere XC_PAR=gpu falls back).
#
#   bash tests/par/rows-grid.sh
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/t.xc" <<'XC'
#import "Stdio.xc"
f32 m[512 * 512];
u32 h[512];
f32 v[512];
i32 main(void)
    {
    for (u32 i in 0..512) : serial v[i] = (f32)(i % 11) * 0.25;
    // Independent elements of a lower triangle: the grid kernel.
    for (u32 i in 0..512)
        for (u32 j in 0..i)
            m[i * 512 + j] = v[i] * v[j] + (f32)(i - j);
    // A running hash along each row: the row kernel.
    for (u32 i in 0..512)
        {
        u32 x = i;
        for (u32 j in 0..i)
            x = x * 31 + (u32)(v[j] * 8.0);
        h[i] = x;
        }
    f64 s = 0.0;
    for (u32 q in 0..512 * 512) : serial s = s + (f64)m[q] * (f64)(q % 7 + 1);
    u64 t = 0;
    for (u32 i in 0..512) : serial t = t * 1000003 + (u64)h[i];
    Stdio.printf("%.1f %lu\n", s, t);
    return 0;
    }
XC
fail=0
for XC in ${XC:-bin/$PLAT/xcc-xc bin/$PLAT/xcc}; do
    [ -x "$XC" ] || continue
    "$XC" -q -O2 --par-style=auto -H . -o "$W/t" "$W/t.xc" > "$W/o" 2>&1 || { echo "FAIL $XC: build"; head -3 "$W/o"; fail=1; continue; }
    # The triangle's kernel says xgrid= (once per GPU language the target
    # carries: Metal on a Mac, PTX and SPIR-V on Linux); the hash's, which
    # writes h, never does.
    n=$(strings "$W/t" | grep -c 'xgrid=512')
    [ "$n" -ge 1 ] || { echo "FAIL $XC: no kernel says xgrid=512"; fail=1; }
    if strings "$W/t" | grep 'xgrid=' | grep -q 'glob=h:'; then
        echo "FAIL $XC: the running hash's kernel says xgrid=, wanted the triangle's alone"; fail=1
    fi
    want=$(XC_PAR=cpu XC_PAR_THREADS=1 "$W/t")
    for run in "cpu 3" "cpu 16" "gpu 0"; do
        set -- $run
        got=$(XC_PAR=$1 XC_PAR_THREADS=$([ "$2" = 0 ] && echo "" || echo $2) "$W/t")
        [ "$got" = "$want" ] || { echo "FAIL $XC: XC_PAR=$1 threads $2 gives '$got', one thread '$want'"; fail=1; }
    done
done
[ $fail = 0 ] && echo "rows-grid: ok"
exit $fail
