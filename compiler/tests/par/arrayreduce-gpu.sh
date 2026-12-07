#!/bin/bash
# arrayreduce-gpu.sh — an array reduction over 32-bit integers runs on Metal,
# CUDA and Vulkan (#143). par_array_reduce_gpu's blocks (a threadgroup copy of the
# array on Metal, and atomics on the array itself), the u32, u16 and u8 blocks
# of par_array_reduce and the narrow blocks of par_array_reduce_minmax (whose
# kernels work on a 32-bit copy of the array, #143 3f) must report their items
# on the GPU under XC_PAR=gpu; the u64 blocks stay on the CPU, and the
# compiler says why. Every
# run prints the expected output: the atomics race only now and then, so
# each program runs RUNS times (default 20), under XC_PAR=gpu and under the
# default auto. A block never runs as tiles split between devices.
# The Metal leg runs on macOS on Apple silicon; on Linux each GPU interface
# the host has (Vulkan, CUDA) runs here; from a Mac, the CUDA leg runs on a
# Linux host with an NVIDIA card (XTC_LINUX_CUDA_HOST). With none of them it
# says so and passes.
#
#   [XTC_LINUX_CUDA_HOST=<host>] bash tests/par/arrayreduce-gpu.sh
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCC=${XCC:-bin/$PLAT/xcc-xc}
RUNS=${RUNS:-20}
LH=${XTC_LINUX_CUDA_HOST:-}
metal=0
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] && metal=1
linux=0
[ "$(uname -s)" = Linux ] && linux=1
if [ $metal = 0 ] && [ $linux = 0 ] && [ -z "$LH" ]; then
    echo "arrayreduce-gpu: not macOS on Apple silicon, not Linux, and no XTC_LINUX_CUDA_HOST, nothing to check"
    exit 0
fi
[ -x "$XCC" ] || { echo "arrayreduce-gpu: no compiler at $XCC"; exit 2; }
W=$(mktemp -d "${TMPDIR:-/tmp}/par-arrgpu.XXXXXX")
trap 'rm -rf "${W:?}"' EXIT
fail=0
NAMES="par_array_reduce_gpu par_array_reduce par_array_reduce_minmax par_auto_array_reduce"

# check LEG DIR: the outputs of every run (DIR/<name>.<mode>.<run>, report
# lines included) against the expected ones; DIR/<name>.rep is the first
# XC_PAR=gpu run's report.
check() {
    local leg=$1 d=$2 name mode r
    for name in $NAMES; do
        exp="tests/fixtures/$name.expected.out"
        for mode in gpu auto; do
            for r in $(seq 1 "$RUNS"); do
                f="$d/$name.$mode.$r"
                [ -s "$f" ] || { echo "FAIL $leg $name with XC_PAR=$mode, run $r: no output"; fail=1; break; }
                if ! grep -v '^par:' "$f" | cmp -s - "$exp"; then
                    echo "FAIL $leg $name with XC_PAR=$mode, run $r:"; grep -v '^par:' "$f" | diff - "$exp" | head -5; fail=1; break
                fi
                if grep -q 'items on the GPU in [0-9]* tiles' "$f"; then
                    echo "FAIL $leg $name with XC_PAR=$mode: a block ran as tiles"; fail=1; break
                fi
            done
        done
        grep '^par:' "$d/$name.gpu.1" > "$d/$name.rep" 2>/dev/null
    done
    # Where each block ran, from the first XC_PAR=gpu run's report.
    for b in hist256 hist64k orbits andbits andwide xorbits negs both; do
        grep -q "par: $b: [0-9]* items on the GPU" "$d/par_array_reduce_gpu.rep" ||
            { echo "FAIL $leg par_array_reduce_gpu: block $b did not run on the GPU"; fail=1; }
    done
    grep -q "par: count: [0-9]* items on the GPU" "$d/par_array_reduce.rep" ||
        { echo "FAIL $leg par_array_reduce: the u32 block did not run on the GPU"; fail=1; }
    # The u16 | and u8 & blocks (lines 63 and 82) on a 32-bit copy.
    for at in 63 82; do
        grep -q "par: par_array_reduce.xc:$at: [0-9]* items on the GPU" "$d/par_array_reduce.rep" ||
            { echo "FAIL $leg par_array_reduce: the narrow block at line $at did not run on the GPU"; fail=1; }
    done
    # par_array_reduce_minmax: every block but the u64 one (umax8 and smin16
    # fuse into one).
    for b in umin smax smin umax8+smin16; do
        grep -q "par: $b: [0-9]* items on the GPU" "$d/par_array_reduce_minmax.rep" ||
            { echo "FAIL $leg par_array_reduce_minmax: block $b did not run on the GPU"; fail=1; }
    done
    for n in par_array_reduce par_array_reduce_minmax; do
        k=$(grep -c 'stays on the CPU' "$d/$n.rep")
        [ "${k:-0}" -ge 1 ] || { echo "FAIL $leg $n: no block stayed on the CPU, want the u64 one"; fail=1; }
    done
    # The lifted loops into hist (u32 +=) and into mask and mix (&= and ^=).
    for at in 33 103; do
        grep -q "par: par_auto_array_reduce.xc:$at: [0-9]* items on the GPU" "$d/par_auto_array_reduce.rep" ||
            { echo "FAIL $leg par_auto_array_reduce: the loop at line $at did not run on the GPU"; fail=1; }
    done
    # The compiler names why the u64 arrays stay on the CPU, and warns of no
    # narrow one.
    for n in par_array_reduce par_array_reduce_minmax; do
        grep -q "over 64-bit integers, and its GPU version takes 8-, 16- and 32-bit ones" "$d/$n.err" ||
            { echo "FAIL $leg $n: no warning for the 64-bit array"; fail=1; }
        if grep -q "over 8-bit integers\|over 16-bit integers" "$d/$n.err"; then
            echo "FAIL $leg $n: a narrow array still stays on the CPU"; fail=1
        fi
    done
}

if [ $metal = 1 ]; then
    d="$W/metal"; mkdir -p "$d"
    for name in $NAMES; do
        if ! "$XCC" -q -H . -o "$d/$name" "tests/fixtures/$name.xc" > "$d/$name.err" 2>&1; then
            echo "FAIL metal $name: does not build"; head -5 "$d/$name.err"; fail=1; continue
        fi
        mkdir -p "$d/st-$name"
        for mode in gpu auto; do
            for r in $(seq 1 "$RUNS"); do
                XCC_SETTINGS_DIR="$d/st-$name" XC_PAR=$mode XC_PAR_REPORT=1 timeout 60 "$d/$name" > "$d/$name.$mode.$r" 2>&1 ||
                    { echo "FAIL metal $name with XC_PAR=$mode, run $r: it failed"; head -5 "$d/$name.$mode.$r"; fail=1; break; }
            done
        done
    done
    check metal "$d"
fi

if [ $linux = 1 ]; then
    d0="$W/linux"; mkdir -p "$d0"
    built=""
    for name in $NAMES; do
        if "$XCC" -q -O2 -H . -o "$d0/$name" "tests/fixtures/$name.xc" > "$d0/$name.err" 2>&1; then
            built="$built $name"
        else
            echo "FAIL linux $name: does not build"; head -5 "$d0/$name.err"; fail=1
        fi
    done
    for api in vulkan cuda; do
        d="$W/$api"; mkdir -p "$d"
        for name in $built; do
            cp "$d0/$name.err" "$d/$name.err"
            mkdir -p "$d/st-$name"
            for mode in gpu auto; do
                for r in $(seq 1 "$RUNS"); do
                    XCC_SETTINGS_DIR="$d/st-$name" XC_PAR=$mode XC_PAR_GPU=$api XC_PAR_REPORT=1 timeout 60 "$d0/$name" > "$d/$name.$mode.$r" 2>&1 ||
                        { echo "FAIL $api $name with XC_PAR=$mode, run $r: it failed"; head -5 "$d/$name.$mode.$r"; fail=1; break; }
                done
            done
        done
        # A host without this interface runs every block on the CPU: no leg.
        if ! grep -q 'items on the GPU' "$d/par_array_reduce_gpu.gpu.1" 2>/dev/null; then
            echo "arrayreduce-gpu: no $api GPU here, $api not checked"
            continue
        fi
        check "$api" "$d"
    done
fi

if [ -n "$LH" ]; then
    SSHO="-o BatchMode=yes -o LogLevel=ERROR"
    if ! ssh $SSHO "$LH" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU '; then
        echo "arrayreduce-gpu: no NVIDIA card on $LH, CUDA not checked"
    else
        d="$W/cuda"; mkdir -p "$d"
        built=""
        for name in $NAMES; do
            # Its runtime compiled in: it runs on another machine.
            if "$XCC" -q --no-runtime-lib -A x86_64 -O2 -H . -o "$d/$name" "tests/fixtures/$name.xc" > "$d/$name.err" 2>&1; then
                built="$built $name"
            else
                echo "FAIL cuda $name: does not build"; head -5 "$d/$name.err"; fail=1
            fi
        done
        RD=$(ssh $SSHO "$LH" 'mktemp -d /tmp/xc-arrgpu.XXXXXX') || { echo "FAIL cuda: no scratch dir on $LH"; exit 1; }
        for name in $built; do scp $SSHO -q "$d/$name" "$LH:$RD/$name" || { echo "FAIL cuda: copy to $LH"; fail=1; }; done
        ssh $SSHO "$LH" "cd $RD && for n in $built; do mkdir -p st-\$n; for m in gpu auto; do for r in \$(seq 1 $RUNS); do XCC_SETTINGS_DIR=\$PWD/st-\$n XC_PAR=\$m XC_PAR_REPORT=1 timeout 60 ./\$n > out.\$n.\$m.\$r 2>&1; done; done; done; tar cf - out.* && cd / && rm -rf $RD" > "$d/outs.tar" 2>/dev/null
        (cd "$d" && tar xf outs.tar 2>/dev/null && for f in out.*; do mv "$f" "${f#out.}"; done)
        if ! grep -q 'par: CUDA device' "$d/par_array_reduce_gpu.gpu.1" 2>/dev/null; then
            echo "FAIL cuda: $LH has an NVIDIA card but the program found no CUDA device"; fail=1
        else
            check cuda "$d"
        fi
    fi
fi
[ $fail = 0 ] && echo "arrayreduce-gpu: ok"
exit $fail
