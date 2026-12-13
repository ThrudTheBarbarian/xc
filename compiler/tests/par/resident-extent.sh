#!/bin/bash
# resident-extent.sh — CUDA array residency (#15) when runs cover different
# extents of one array (#1423): a block writes all of an array, which stays
# on the GPU, then a block writes half of it (half-write.xc) or reads and
# writes half of it in place (half-inout.xc); a block that learns to copy
# back overwriting an array another block keeps (learned.xc, each run with
# no learned settings); and a generated chain of half- and whole-array
# blocks (copyback.xc). Built here for x86_64 twice, with the runtime
# compiled in and against this tree's shared libRuntime (what a program
# links by default, copied to the host with it), and run on the Linux CUDA
# host over ssh: each program's output under XC_PAR=gpu, through CUDA and
# through Vulkan (#1444), must be its output under XC_PAR=cpu, in each of
# three runs. Skipped when no host is named or
# it has no NVIDIA card; the shared leg when the runtime library is not built.
#
#   XTC_LINUX_CUDA_HOST=<host> bash tests/par/resident-extent.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
LG=${XTC_LINUX_CUDA_HOST:-}
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
if [ -z "$LG" ]; then
    echo "--- resident-extent: skipped (no XTC_LINUX_CUDA_HOST) ---"; exit 0
fi
if ! ssh $SSHO "$LG" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU '; then
    echo "--- resident-extent: skipped (no NVIDIA card on $LG) ---"; exit 0
fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
R="resident-extent.$$"
ssh $SSHO "$LG" "rm -rf $R; mkdir -p $R" || { echo "FAIL resident-extent: cannot reach $LG"; exit 1; }
fail=0
LIB=support/runtime-lib/x86_64-linux
legs="static"
if [ -f "$LIB/libRuntime.so" ]; then
    scp $SSHO -q "$LIB"/*.so "$LG:$R/" && legs="static shared"
else
    echo "resident-extent: no $LIB/libRuntime.so here, the shared leg skipped"
fi
for leg in $legs; do
for q in half-write half-inout learned copyback; do
    p="$q-$leg"
    lf="--no-runtime-lib"; [ $leg = shared ] && lf=""
    timeout 900 "$XC" -q -A x86_64 -dynamic $lf -H . -O2 -o "$W/$p" "tests/par/resident-extent/$q.xc" > "$W/$p.b" 2>&1 \
        || { echo "FAIL resident-extent: $q.xc does not build ($leg)"; head -3 "$W/$p.b"; fail=1; continue; }
    scp $SSHO -q "$W/$p" "$LG:$R/$p" || { echo "FAIL resident-extent: copy of $p to $LG"; fail=1; continue; }
    out=$(ssh $SSHO "$LG" "cd $R && export LD_LIBRARY_PATH=\$PWD && XC_PAR=cpu timeout 120 ./$p > $p.cpu 2>&1;
        XC_PAR=gpu XC_PAR_REPORT=1 timeout 120 ./$p > $p.rep 2>&1;
        grep -q 'par: CUDA device' $p.rep || { echo nocuda; exit 0; }
        bad=0; for api in cuda vulkan; do for r in 1 2 3; do rm -f \$HOME/.config/$p.conf; XC_PAR=gpu XC_PAR_GPU=\$api timeout 120 ./$p > $p.gpu 2>&1; cmp -s $p.gpu $p.cpu || bad=\$((bad + 1)); done; done
        rm -f \$HOME/.config/$p.conf; echo \$bad")
    case "$out" in
        nocuda) echo "FAIL resident-extent: $p did not find the CUDA device on $LG ($leg)"; fail=1 ;;
        0) ;;
        *) echo "FAIL resident-extent: $q.xc ($leg runtime) differs from the CPU in $out of 6 GPU runs, CUDA and Vulkan ($LG)"; fail=1 ;;
    esac
done
done
ssh $SSHO "$LG" "rm -rf $R"
[ $fail -eq 0 ] && echo "--- resident-extent: pass ($legs; $LG) ---"
exit $fail
