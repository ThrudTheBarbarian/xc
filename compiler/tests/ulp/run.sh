#!/bin/bash
# run.sh — measures the deterministic Math routines (MathDet.xc, #2107,
# #2145) against a high-precision reference and prints the worst error of
# each. The float measurement is exhaustive over all 2^32 inputs for exp, ln,
# tanh, sin, cos and atan (calls lasting a few seconds with -fopenmp on a
# 32-thread host); pow, atan2 and the double functions use a large random
# sample plus the ranges around 1, overflow and underflow, multiples of pi/2
# and the atan/atan2 cutoffs. Long double is the reference for float; for
# double it is __float128 (quadmath, x86-64 Linux with gcc) or x86-64's
# 80-bit long double. Other hosts (arm64 macOS, where long double is double)
# skip the double part.
#
#   bash tests/ulp/run.sh               # quick sample of everything
#   bash tests/ulp/run.sh f32           # exhaustive float + sampled pow
#   bash tests/ulp/run.sh f64 [N]       # double sample (default 20 million)
#   bash tests/ulp/run.sh bounds        # the boundary sweeps only
#   bash tests/ulp/run.sh quick [N]
#   XC=bin/linux/xcc-xc CC=gcc bash tests/ulp/run.sh f32
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
CC=${CC:-cc}
MODE=${1:-quick}
N=${2:-20000000}
EXT=$( [ "$PLAT" = osx ] && echo dylib || echo so )
[ -x "$XC" ] || { echo "run.sh: no compiler at $XC"; exit 2; }
W=$(mktemp -d "${TMPDIR:-/tmp}/ulp.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
"$XC" -q -H . --emit-lib -o "$W/libulpmath.$EXT" tests/ulp/ulpmath.xc > "$W/lib.err" 2>&1 \
    || { echo "run.sh: ulpmath.xc does not build:"; head -5 "$W/lib.err"; exit 1; }
CFLAGS="-O2"
if printf 'int main(void){return 0;}\n' > "$W/omp.c" && "$CC" -fopenmp -o "$W/omp" "$W/omp.c" > /dev/null 2>&1; then
    CFLAGS="$CFLAGS -fopenmp"
fi
LIBS="-lm"
if [ "$PLAT" = linux ] && printf '#include <quadmath.h>\nint main(void){return expq(1.0Q)==0;}\n' > "$W/q.c" \
    && "$CC" -DUSE_QUADMATH -o "$W/q" "$W/q.c" -lquadmath > /dev/null 2>&1; then
    CFLAGS="$CFLAGS -DUSE_QUADMATH"
    LIBS="$LIBS -lquadmath"
fi
"$CC" $CFLAGS -o "$W/ulpcheck" tests/ulp/ulpcheck.c -L"$W" -lulpmath -Wl,-rpath,"$W" $LIBS > "$W/cc.err" 2>&1 \
    || { echo "run.sh: ulpcheck.c does not build:"; head -10 "$W/cc.err"; exit 1; }
"$W/ulpcheck" "$MODE" "$N"
