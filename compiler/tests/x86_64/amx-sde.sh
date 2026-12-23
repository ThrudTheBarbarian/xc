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
# The emulator sometimes stops a program at start-up with "Non-fixed
# application mmap request overlapping with existing Pin mapping" (exit 127,
# before any output is flushed): its own mappings can sit where the runtime
# asks for the class arena (a hint, not MAP_FIXED, at 0x10000000), and Pin
# refuses instead of placing the arena elsewhere. Runs have address-space
# randomisation off (setarch -R), and a run that stops that way is run again:
# int8 up to three times, then it fails; the bf16 runs, which meet it about
# half the time, up to five, then they are reported skipped (bf16 on silicon
# is amx-native.sh's). Any other failure fails at once.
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
run() {  # <sde cpu> <mix file> -> stdout of the program, retried on a Pin mapping clash
    local n
    for n in 1 2 3; do
        run1 "$@" > "$W/r.out" 2> "$W/r.err"
        grep -q 'existing Pin mapping' "$W/r.err" "$2" 2>/dev/null || break
    done
    cat "$W/r.out"; cat "$W/r.err" >&2
}
run1() {
    if [ -n "$HOST" ]; then
        ssh "$HOST" "cd \$HOME/scratch/amx-sde && XC_SIMD=avx512 setarch -R \${SDE:-\$(ls -d \$HOME/opt/sde-external-*/ | tail -1)sde64} -$1 -mix -omix mix.txt -- ./mi8 && cat mix.txt > /dev/stderr" 2> "$2"
    else
        XC_SIMD=avx512 setarch -R "${SDE:?SDE= names sde64}" "-$1" -mix -omix "$2" -- "$W/mi8"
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
# bf16 under :goal(speed): the AMX tier as a Sapphire Rapids, the exact one
# as a Skylake-X, each naming its tier (XC_MATMUL_NOTE).
"$XC" -q -O2 -A x86_64 -o "$W/bfs" tests/fixtures/matmul_bf16_speed.xc 2> "$W/build.log" \
    || { echo "amx-sde: matmul_bf16_speed does not build: $(head -3 "$W/build.log")"; exit 1; }
[ -n "$HOST" ] && scp -q "$W/bfs" "$HOST:scratch/amx-sde/bfs"
for c in spr:amx skx:exact; do
    for n in 1 2 3 4 5; do
        if [ -n "$HOST" ]; then
            ssh "$HOST" "cd \$HOME/scratch/amx-sde && XC_SIMD=avx512 XC_MATMUL_NOTE=1 setarch -R \${SDE:-\$(ls -d \$HOME/opt/sde-external-*/ | tail -1)sde64} -${c%%:*} -- ./bfs" > "$W/bo" 2> "$W/be"
        else
            XC_SIMD=avx512 XC_MATMUL_NOTE=1 setarch -R "$SDE" "-${c%%:*}" -- "$W/bfs" > "$W/bo" 2> "$W/be"
        fi
        grep -q 'existing Pin mapping' "$W/be" || break
    done
    if grep -q 'existing Pin mapping' "$W/be"; then
        echo "amx-sde: bf16 ${c%%:*} skipped: the emulator would not start it in five tries (Pin mapping clash)"
        continue
    fi
    cmp -s "$W/bo" tests/fixtures/matmul_bf16_speed.expected.out \
        || { echo "FAIL bf16 ${c%%:*}: $(head -3 "$W/bo" | tr '\n' ' ') | $(grep -v '^xc:' "$W/be" | tail -2 | tr '\n' ' ')"; fail=1; }
    grep -q "^xc: bf16 matmul: ${c#*:}\$" "$W/be" || { echo "FAIL bf16 ${c%%:*}: tier $(grep '^xc:' "$W/be" | tr '\n' ' ') (want ${c#*:})"; fail=1; }
done
[ "$fail" = 0 ] && echo "amx-sde: ok" || echo "amx-sde: FAILED"
exit $fail
