#!/bin/bash
# ptx-float-zero.sh — a float register's zero starting value in a CUDA kernel
# (#2162). A float local declared without a value and set on one path of an
# if keeps a zero starting value in the IR as an integer immediate; the PTX
# printers wrote `mov.f32 %v, 0;`, which ptxas refuses ("Arguments mismatch
# for instruction 'mov'"). Both printers must spell it in the register's
# type: 0f00000000 for f32, 0d0000000000000000 for f64, and no mov.f32 or
# mov.f64 may take a bare integer literal. Every compiler that can build the
# win64 program is checked, and the two must produce the same PTX text.
#
#   bash tests/par/ptx-float-zero.sh
set -u
export XC_PAR_REMOTE=none XC_PAR_FUSE_INLINE=0
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/m.xc" <<'XC'
#import "Stdio.xc"
class K
{
    float* fs_; double* ds_; i64 lo; i64 hi;
    void run(void)
    {
        float* fs = fs_;
        double* ds = ds_;
        for (i64 i = lo; i < hi; i++)
            {
            float f;
            if (fs[i] > 1.0f)
                f = 2.0f;
            fs[i] = f;
            double d;
            if (ds[i] > 1.0)
                d = 2.0;
            ds[i] = d;
            }
    }
}
i32 main(void)
{
    i64 n = 100000;
    K* k = new K();
    float* a = new float[100000];
    double* b = new double[100000];
    for (i64 j = 0; j < n; j++) { a[j] = (float)j; b[j] = (double)j; }
    k.fs_ = a; k.ds_ = b; k.lo = 0; k.hi = n; k.run();
    Stdio.printf("%f %f\n", (double)a[0], b[0]);
    return 0;
}
XC
first=
# Every PTX kernel string in the assembly: the .byte data of the win64 build.
cat > "$W/ptx.py" <<'PY'
import re, sys
s = open(sys.argv[1], errors='replace').read()
bs = bytearray()
for m in re.finditer(r'^\s*\.byte\s+(.*)$', s, re.M):
    for v in m.group(1).split(','):
        try:
            bs.append(int(v.strip(), 0) & 255)
        except ValueError:
            pass
for m in re.finditer(rb'// xcpar ptx[^\x00]*byval[^\x00]*', bs):
    sys.stdout.buffer.write(m.group(0) + b'\n')
PY
for C in xcc-xc xcc; do
    X=bin/$PLAT/$C
    [ -x "$X" ] || continue
    "$X" -q -S -O2 -A win64 -H . -Wno-par-gpu -o "$W/m.$C.s" "$W/m.xc" > "$W/b.$C" 2>&1 \
        || { echo "FAIL ptx-float-zero ($C): does not build"; head -3 "$W/b.$C"; fail=1; continue; }
    python3 "$W/ptx.py" "$W/m.$C.s" > "$W/p.$C" || true
    P="$W/p.$C"
    [ -s "$P" ] || { echo "FAIL ptx-float-zero ($C): no PTX kernel in the build"; fail=1; continue; }
    grep -q 'mov\.f32 %v[0-9]*, 0f00000000;' "$P" \
        || { echo "FAIL ptx-float-zero ($C): no float zero literal in the PTX"; grep -a 'mov\.f32' "$P" | head -5; fail=1; }
    grep -q 'mov\.f64 %v[0-9]*, 0d0000000000000000;' "$P" \
        || { echo "FAIL ptx-float-zero ($C): no double zero literal in the PTX"; grep -a 'mov\.f64' "$P" | head -5; fail=1; }
    if grep -aE 'mov\.f(32|64) +%[A-Za-z0-9_]+, +-?[0-9]+;' "$P" | head -3 | grep -q .; then
        echo "FAIL ptx-float-zero ($C): a float mov takes an integer literal"; fail=1
    fi
    if [ -z "$first" ]; then first="$P"
    elif ! cmp -s "$first" "$P"; then
        echo "FAIL ptx-float-zero: the PTX printers differ"; diff <(cat "$first") <(cat "$P") | head -5; fail=1
    fi
done
[ -n "$first" ] || { echo "FAIL ptx-float-zero: no compiler at bin/$PLAT"; exit 1; }
[ $fail = 0 ] && echo "ptx-float-zero: pass"
exit $fail
