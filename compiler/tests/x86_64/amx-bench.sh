#!/bin/bash
# amx-bench.sh — the AMX benchmark kit (#154): everything a short session on
# an AMX machine needs, built here, nothing compiled there. It builds, for
# x86-64 Linux and static (no runtime library or glibc to match), the int8
# and bf16 GEMM benchmarks (tests/x86_64/amx-bench/) and the fixtures
# matmul_int8, matmul_bf16 and matmul_bf16_speed, and writes run.sh, which:
#   - prints the CPU and its AMX/AVX-512 flags;
#   - runs the fixtures, each kernel naming its tier (XC_MATMUL_NOTE);
#   - times int8 GEMM with AMX (as built), VNNI, AVX-512 widened, AVX2 and
#     the base tier, and bf16 GEMM (exact and :goal(speed)) with AMX,
#     AVX512-BF16, the exact kernel, AVX2 and base, each best of several runs.
#
#   bash tests/x86_64/amx-bench.sh [--run user@host] [out-dir]
#
# Without --run it leaves the kit in out-dir (default ./amx-kit) and a
# tarball beside it. With --run it copies the kit to a scratch directory on
# that machine, runs it there, prints the results and removes the directory.
set -u
cd "$(dirname "$0")/../.." || exit 1
HOST=""
if [ "${1:-}" = "--run" ]; then HOST=${2:?--run needs user@host}; shift 2; fi
OUT=${1:-amx-kit}
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
XC=${XC:-bin/$XC_PLAT/xcc-xc}
rm -rf "$OUT" && mkdir -p "$OUT" || exit 1
for f in tests/x86_64/amx-bench/gemm_int8.xc tests/x86_64/amx-bench/gemm_bf16.xc \
         tests/fixtures/matmul_int8.xc tests/fixtures/matmul_bf16.xc tests/fixtures/matmul_bf16_speed.xc; do
    b=$(basename "$f" .xc)
    "$XC" -q -O3 -A x86_64 -static -o "$OUT/$b" "$f" 2> "$OUT/$b.log" || { echo "amx-bench: $b does not build: $(head -3 "$OUT/$b.log")"; exit 1; }
    rm -f "$OUT/$b.log"
    [ -f "tests/fixtures/$b.expected.out" ] && cp "tests/fixtures/$b.expected.out" "$OUT/"
done
cat > "$OUT/run.sh" <<'RUN'
#!/bin/bash
# The AMX kit's runner (tests/x86_64/amx-bench.sh writes it): run it in its
# own directory. Sizes for the timings: BENCH_SIZES (default 256 1024 2048).
cd "$(dirname "$0")" || exit 1
SIZES=${BENCH_SIZES:-256 1024 2048}
SMALL=$(echo $SIZES | tr ' ' '\n' | awk '$1 <= 1024' | tr '\n' ' ')
echo "== machine"
grep -m1 'model name' /proc/cpuinfo
echo "cpus: $(nproc)   kernel: $(uname -r)"
echo "flags: $(grep -m1 '^flags' /proc/cpuinfo | tr ' ' '\n' | grep -E '^(amx|avx512_vnni|avx512_bf16|avx512f|avx_vnni)' | sort | tr '\n' ' ')"
echo "== fixtures"
fail=0
for f in matmul_int8 matmul_bf16 matmul_bf16_speed; do
    XC_MATMUL_NOTE=1 ./$f > $f.out 2> $f.err
    if cmp -s $f.out $f.expected.out; then r=ok; else r=WRONG; fail=1; fi
    echo "$f: $r   $(sort -u $f.err | tr '\n' ' ')"
done
t() {  # <label> <env> <binary> <sizes>
    echo "-- $1"
    env XC_MATMUL_NOTE=1 $2 ./$3 $4 2>&1 | sed 's/^/   /'
}
echo "== int8 GEMM (u8 x s8 -> i32), one thread, best of several"
t "AMX (as built)" "" gemm_int8 "$SIZES"
t "AVX-512 VNNI" "XC_MATMUL_KERNEL=vnni" gemm_int8 "$SIZES"
t "AVX-512 widened" "XC_MATMUL_KERNEL=widen" gemm_int8 "$SIZES"
t "AVX2" "XC_SIMD=avx2" gemm_int8 "$SMALL"
t "base" "XC_SIMD=base" gemm_int8 "$SMALL"
echo "== bf16 GEMM (bf16 -> f32), exact (default goal) then :goal(speed), one thread"
t "AMX for speed (as built)" "" gemm_bf16 "$SIZES"
t "AVX512-BF16 for speed" "XC_MATMUL_KERNEL=vnni" gemm_bf16 "$SIZES"
t "exact kernel for speed" "XC_MATMUL_KERNEL=exact" gemm_bf16 "$SIZES"
t "AVX2" "XC_SIMD=avx2" gemm_bf16 "$SMALL"
t "base" "XC_SIMD=base" gemm_bf16 "$SMALL"
[ "$fail" = 0 ] && echo "== kit: ok" || echo "== kit: a fixture was WRONG"
exit $fail
RUN
chmod +x "$OUT/run.sh"
tar -czf "$OUT.tar.gz" -C "$(dirname "$OUT")" "$(basename "$OUT")" || exit 1
echo "amx-bench: kit in $OUT ($(du -sh "$OUT.tar.gz" | cut -f1) as $OUT.tar.gz)"
[ -z "$HOST" ] && exit 0
SSH="ssh -o BatchMode=yes -o ConnectTimeout=15"
R=$($SSH "$HOST" 'mktemp -d "$HOME/xc-amx-kit.XXXXXX"') || { echo "amx-bench: cannot reach $HOST"; exit 1; }
case "$R" in */xc-amx-kit.??????) ;; *) echo "amx-bench: unexpected scratch directory '$R'"; exit 1 ;; esac
trap '$SSH "$HOST" "rm -rf '"'"'$R'"'"'"' EXIT
scp -q -o BatchMode=yes "$OUT".tar.gz "$HOST:$R/kit.tar.gz" || { echo "amx-bench: copy failed"; exit 1; }
$SSH "$HOST" "cd '$R' && tar -xzf kit.tar.gz && ./$(basename "$OUT")/run.sh"
