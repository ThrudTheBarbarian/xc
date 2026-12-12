#!/bin/bash
# resident-extent.sh — CUDA array residency (#15) when runs cover different
# extents of one array (#1423): a block writes all of an array, which stays
# on the GPU, then a block writes half of it (half-write.xc) or reads and
# writes half of it in place (half-inout.xc); a block that learns to copy
# back overwriting an array another block keeps (learned.xc, each run with
# no learned settings); and a generated chain of half- and whole-array
# blocks (copyback.xc). Built here for x86_64 with the
# runtime compiled in, run on the Linux CUDA host over ssh: each program's
# output under XC_PAR=gpu must be its output under XC_PAR=cpu, in each of
# three runs. Skipped when no host is named or it has no NVIDIA card.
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
for p in half-write half-inout learned copyback; do
    timeout 900 "$XC" -q -A x86_64 -dynamic --no-runtime-lib -H . -O2 -o "$W/$p" "tests/par/resident-extent/$p.xc" > "$W/$p.b" 2>&1 \
        || { echo "FAIL resident-extent: $p.xc does not build"; head -3 "$W/$p.b"; fail=1; continue; }
    scp $SSHO -q "$W/$p" "$LG:$R/$p" || { echo "FAIL resident-extent: copy of $p to $LG"; fail=1; continue; }
    out=$(ssh $SSHO "$LG" "cd $R && XC_PAR=cpu timeout 120 ./$p > $p.cpu 2>&1;
        XC_PAR=gpu XC_PAR_REPORT=1 timeout 120 ./$p > $p.rep 2>&1;
        grep -q 'par: CUDA device' $p.rep || { echo nocuda; exit 0; }
        bad=0; for r in 1 2 3; do rm -f \$HOME/.config/$p.conf; XC_PAR=gpu timeout 120 ./$p > $p.gpu 2>&1; cmp -s $p.gpu $p.cpu || bad=\$((bad + 1)); done
        rm -f \$HOME/.config/$p.conf; echo \$bad")
    case "$out" in
        nocuda) echo "FAIL resident-extent: $p did not find the CUDA device on $LG"; fail=1 ;;
        0) ;;
        *) echo "FAIL resident-extent: $p.xc differs from the CPU in $out of 3 CUDA runs ($LG)"; fail=1 ;;
    esac
done
ssh $SSHO "$LG" "rm -rf $R"
[ $fail -eq 0 ] && echo "--- resident-extent: pass ($LG) ---"
exit $fail
