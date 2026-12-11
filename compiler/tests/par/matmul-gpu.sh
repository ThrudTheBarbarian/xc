#!/bin/bash
# matmul-gpu.sh — par blocks that compute one element of a matrix product per
# work item run as the GPU runtime's tiles (ParGemmGpu.xc), and give the CPU's
# result bit for bit (tests/fixtures/par_matmul_gpu.xc checks every element).
#
# The fixture is built with every GPU form (-fpar-kernels=all), each of its
# float blocks must carry the mm= word in every form, and then it runs with
# XC_PAR=gpu and XC_MM_STRICT=1 (a speed block must give the fused chain):
# its output must be the expected one, and XC_PAR_REPORT must say each f32
# block (and through CUDA or Vulkan each f64 block) ran as tiles. With
# XC_PAR_MATMUL=0 the blocks' own kernels run instead, to the same output.
#
#   bash tests/par/matmul-gpu.sh                   # this Mac (Metal), bin/osx/xcc-xc
#   REMOTE=<ssh host> ARCH=x86_64 GPU=cuda bash tests/par/matmul-gpu.sh
#   REMOTE=<ssh host> ARCH=x86_64 GPU=vulkan bash tests/par/matmul-gpu.sh
#   REMOTE=<ssh host> ARCH=arm64-linux GPU=vulkan STRICT=0 F64=0 bash tests/par/matmul-gpu.sh
#
# STRICT=0 accepts the separate multiply and add for a speed block too: a
# Raspberry Pi 5's V3D computes GLSL's Fma that way, as Vulkan allows. F64=0
# for a device without 64-bit floats (V3D), where the f64 block stays on the
# CPU.
#
# REMOTE runs the build on a Linux machine with that GPU interface (the
# program is copied to its /tmp). Run from compiler/. Exits non-zero on a
# difference.
set -u
cd "$(dirname "$0")/../.." || exit 2
case "$(uname -s)" in Darwin) PLAT=osx ;; *) PLAT=linux ;; esac
XCC=${XCC:-bin/$PLAT/xcc-xc}
ARCH=${ARCH:-}
REMOTE=${REMOTE:-}
GPU=${GPU:-}
STRICT=${STRICT:-1}
F64=${F64:-1}
[ -x "$XCC" ] || { echo "matmul-gpu: no compiler at $XCC"; exit 2; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/matmul-gpu.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT
SRC=tests/fixtures/par_matmul_gpu.xc
EXP=tests/fixtures/par_matmul_gpu.expected.out
fail=0

if ! "$XCC" -q -H . -fpar-kernels=all ${ARCH:+-A "$ARCH"} -o "$WORK/mm" "$SRC" > "$WORK/build.err" 2>&1; then
    echo "FAIL: the fixture does not build"; sed 's/^/    /' "$WORK/build.err" | head -5
    exit 1
fi

# Three f32 blocks with four forms each (MSL, PTX, WGSL, SPIR-V), and an f64
# block with a PTX and a SPIR-V form.
words=$(strings -n 8 "$WORK/mm" | grep -c '^// xcpar .* mm=')
wantw=14
if [ "$words" -ne "$wantw" ]; then
    echo "FAIL: $words kernel headers carry mm=, not $wantw"
    fail=1
fi

run() {   # run <env...>: the fixture's output in $WORK/out, the runtime's report lines in $WORK/err
    local rc
    if [ -n "$REMOTE" ]; then
        # In a directory of its own, with the libRuntime it was linked
        # against (make runtime-libs) beside it, where it looks first.
        local d=/tmp/matmul-gpu.$$ libs=
        local row=$ARCH
        case $row in *-linux) ;; *) row=$row-linux ;; esac
        strings -n 8 "$WORK/mm" | grep -q 'libRuntime' && libs=$(ls support/runtime-lib/$row/lib*.so 2>/dev/null)
        ssh "$REMOTE" "mkdir -p $d" && scp -q "$WORK/mm" $libs "$REMOTE:$d/" &&
        ssh "$REMOTE" "$* XC_PAR_GPU=${GPU:-cuda} timeout 120 $d/mm" > "$WORK/all" 2>&1
        rc=$?
        ssh "$REMOTE" "rm -rf $d"
    else
        env "$@" timeout 120 "$WORK/mm" > "$WORK/all" 2>&1
        rc=$?
    fi
    grep -v '^par: ' "$WORK/all" > "$WORK/out"
    grep '^par: ' "$WORK/all" > "$WORK/err"
    return $rc
}

# f32 blocks: 8 accuracy + 8 speed + 1 view; f64: 2 more through CUDA or
# Vulkan.
want=17
[ -n "$REMOTE" ] && [ "$F64" = 1 ] && want=19
strict=
[ "$STRICT" = 1 ] && strict=XC_MM_STRICT=1
if ! run XC_PAR=gpu $strict XC_PAR_REPORT=1 || ! cmp -s "$WORK/out" "$EXP"; then
    echo "FAIL with XC_PAR=gpu:"; diff "$WORK/out" "$EXP" | head -10 | sed 's/^/    /'
    fail=1
fi
# The products of few rows (at most 8) run as the skinny kernel where the
# GPU's kind has one (#927): two of the blocks here on Metal and on CUDA (its
# row form, for B contiguous along k, takes both), one of the tensor products
# below on Metal; the rest as tiles.
skwant=0
[ -z "$REMOTE" ] && [ "$PLAT" = osx ] && skwant=2
[ -n "$REMOTE" ] && [ "${GPU:-cuda}" = cuda ] && skwant=2
tiles=$(grep -c 'a matrix product, run as tiles' "$WORK/err")
skinny=$(grep -c 'a matrix product of few rows, run skinny' "$WORK/err")
if [ "$tiles" -ne $((want - skwant)) ] || [ "$skinny" -ne "$skwant" ]; then
    echo "FAIL: $tiles runs as tiles and $skinny skinny, not $((want - skwant)) and $skwant"
    grep 'par: mm_' "$WORK/err" | grep -vE 'run as tiles|run skinny' | head -5 | sed 's/^/    /'
    fail=1
fi
if ! run XC_PAR=gpu XC_PAR_MATMUL=0 XC_PAR_REPORT=1 || ! cmp -s "$WORK/out" "$EXP"; then
    echo "FAIL with XC_PAR_MATMUL=0:"; diff "$WORK/out" "$EXP" | head -10 | sed 's/^/    /'
    fail=1
fi
if grep -qE 'a matrix product(, run as tiles| of few rows, run skinny)' "$WORK/err"; then
    echo "FAIL: XC_PAR_MATMUL=0 still ran tiles"
    fail=1
fi
# tensor<T, 2>.matmul (tests/fixtures/par_tensor_matmul.xc): its products
# are par blocks named tensor_matmul_<T>, one f32 and one f64 block, each
# with the mm= word in every form. On the GPU, each f32 product past the
# calling thread's size runs as tiles (8; through CUDA or Vulkan the two f64
# ones too); on the CPU, as C's tiles on the threads; with XC_PAR_MATMUL=0,
# as the block's own loops. Every run must give the expected output, which
# checks each element bit for bit.
TSRC=tests/fixtures/par_tensor_matmul.xc
TEXP=tests/fixtures/par_tensor_matmul.expected.out
if ! "$XCC" -q -H . -fpar-kernels=all ${ARCH:+-A "$ARCH"} -o "$WORK/mm" "$TSRC" > "$WORK/build.err" 2>&1; then
    echo "FAIL: the tensor fixture does not build"; sed 's/^/    /' "$WORK/build.err" | head -5
    fail=1
else
    words=$(strings -n 8 "$WORK/mm" | grep -c '^// xcpar .* mm=')
    if [ "$words" -ne 6 ]; then
        echo "FAIL: $words of the tensor fixture's kernel headers carry mm=, not 6"
        fail=1
    fi
    want=8
    [ -n "$REMOTE" ] && [ "$F64" = 1 ] && want=10
    for mode in "XC_PAR=gpu" "XC_PAR=cpu" "XC_PAR=gpu XC_PAR_MATMUL=0"; do
        if ! run $mode XC_PAR_REPORT=1 || ! cmp -s "$WORK/out" "$TEXP"; then
            echo "FAIL tensor fixture with $mode:"; diff "$WORK/out" "$TEXP" | head -10 | sed 's/^/    /'
            fail=1
        fi
        tiles=$(grep -c 'tensor_matmul_f[0-9]*: a matrix product, run as tiles' "$WORK/err")
        skinny=$(grep -c 'tensor_matmul_f[0-9]*: a matrix product of few rows, run skinny' "$WORK/err")
        tsk=0
        [ -z "$REMOTE" ] && [ "$PLAT" = osx ] && tsk=1
        case $mode in
        "XC_PAR=gpu") [ "$tiles" -eq $((want - tsk)) ] && [ "$skinny" -eq "$tsk" ] \
                          || { echo "FAIL: $tiles tensor products ran as tiles and $skinny skinny, not $((want - tsk)) and $tsk"; fail=1; } ;;
        *) [ $((tiles + skinny)) -eq 0 ] || { echo "FAIL: $tiles tensor products ran as tiles and $skinny skinny with $mode"; fail=1; } ;;
        esac
    done
fi
echo "--- par matmul-gpu${ARCH:+ ($ARCH)}${GPU:+ $GPU}: $([ $fail = 0 ] && echo ok || echo FAIL) ---"
[ $fail = 0 ]
