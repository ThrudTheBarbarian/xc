#!/bin/bash
# amx-sde.sh — the int8 matrix kernels' AMX tier (#154) under Intel's Software
# Development Emulator, which runs AMX on any x86-64. No machine here has AMX,
# so this is what keeps the tier covered: matmul_int8 is built for x86-64 and
# run as a Sapphire Rapids (sde64 -spr; also -gnr with AMX_SDE_CPUS) at the
# AVX-512 tier. It must print its expected output, and the instruction mix
# must show tile dot products executed (the AMX tier was chosen, not the VNNI
# or widened one). Then as a Skylake-X (AVX-512 without VNNI or AMX), which
# must give the same output with no tile or VNNI instruction executed.
#
#   SDE=/path/to/sde64 bash tests/x86_64/amx-sde.sh
#
# On a host that is not x86-64 Linux, AMX_SDE_HOST=<ssh host> runs the
# program there (SDE in ~/opt there, or SDE= naming it). A missing SDE fails.
set -u
cd "$(dirname "$0")/../.." || exit 1
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC=${XC:-bin/$XC_PLAT/xcc-xc}
HOST=${AMX_SDE_HOST:-}
CPUS=${AMX_SDE_CPUS:-spr}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
"$XC" -q -O2 -A x86_64 -o "$W/mi8" tests/fixtures/matmul_int8.xc 2> "$W/build.log" \
    || { echo "amx-sde: matmul_int8 does not build: $(head -3 "$W/build.log")"; exit 1; }
cp tests/fixtures/matmul_int8.expected.out "$W/expected"
run() {  # <sde cpu> <mix file> -> stdout of the program
    if [ -n "$HOST" ]; then
        ssh "$HOST" "cd \$HOME/scratch/amx-sde && XC_SIMD=avx512 \${SDE:-\$(ls -d \$HOME/opt/sde-external-*/ | tail -1)sde64} -$1 -mix -omix mix.txt -- ./mi8 && cat mix.txt > /dev/stderr" 2> "$2"
    else
        XC_SIMD=avx512 "${SDE:?SDE= names sde64}" "-$1" -mix -omix "$2" -- "$W/mi8"
    fi
}
if [ -n "$HOST" ]; then
    ssh "$HOST" 'mkdir -p $HOME/scratch/amx-sde' && scp -q "$W/mi8" "$HOST:scratch/amx-sde/mi8" \
        || { echo "amx-sde: cannot copy to $HOST"; exit 1; }
fi
fail=0
for c in $CPUS; do
    run "$c" "$W/mix-$c" > "$W/out-$c" 2> /dev/null
    cmp -s "$W/out-$c" "$W/expected" || { echo "FAIL $c: $(diff "$W/out-$c" "$W/expected" | head -3 | tr '\n' ' ')"; fail=1; }
    grep -qiE '^ *\*?TDPB[SU][SU]D +[1-9]' "$W/mix-$c" || { echo "FAIL $c: no tile dot product executed (the AMX tier was not chosen)"; fail=1; }
done
run skx "$W/mix-skx" > "$W/out-skx" 2> /dev/null
cmp -s "$W/out-skx" "$W/expected" || { echo "FAIL skx: $(diff "$W/out-skx" "$W/expected" | head -3 | tr '\n' ' ')"; fail=1; }
grep -qiE '^ *\*?(TDPB[SU][SU]D|VPDPBUSD) +[1-9]' "$W/mix-skx" && { echo "FAIL skx: a tile or VNNI instruction ran on a CPU without them"; fail=1; }
[ "$fail" = 0 ] && echo "amx-sde: ok" || echo "amx-sde: FAILED"
exit $fail
