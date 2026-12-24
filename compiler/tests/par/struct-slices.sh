#!/bin/bash
# struct-slices.sh — sliced device copies of arrays of structs (#146). The
# blocks in tests/par/struct-slices/wide.xc use some fields of a 32-byte
# struct each: two 4-byte fields read, one written; a 2-byte and a 1-byte
# field read; a 1-byte field written; and one written for some items alone.
# Run on the CPU, on the GPU in the plain form (XC_PAR_SLICE=0) and in the
# sliced one (XC_PAR_SLICE=1), the program must print the same, host writes
# between runs included; and with XC_PAR_REPORT the sliced runs must say
# what they moved. Here on the host's own GPU (arm64 macOS; x86-64 Linux with
# a GPU), else that leg is skipped; and with XTC_LINUX_CUDA_HOST, through
# CUDA and through Vulkan on that host's NVIDIA card.
#
#   [XTC_LINUX_CUDA_HOST=<host>] bash tests/par/struct-slices.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
[ -n "${XC:-}" ] && XCS=$XC
F=tests/par/struct-slices/wide.xc
LG=${XTC_LINUX_CUDA_HOST:-}
SSHO="-o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10"
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
FAIL() { echo "FAIL struct-slices: $*"; fail=1; }

# check <label> <cpu> <plain> <sliced>: the outputs of one GPU's two forms.
check() {
    local label=$1 cpu=$2 o0=$3 o1=$4 v got line n
    for v in 0 1; do
        if [ $v = 0 ]; then got=$(grep -v '^par: ' "$o0"); else got=$(grep -v '^par: ' "$o1"); fi
        [ "$got" = "$(cat "$cpu")" ] || FAIL "$label: XC_PAR_SLICE=$v printed '$got', the CPU '$(cat "$cpu")'"
    done
    if ! grep -q "items on the GPU" "$o1"; then
        echo "struct-slices: $label: no GPU ran the blocks, the report not checked"; return 1
    fi
    for line in "twofields: sliced: 8 bytes an element up, 4 back, of 32" \
                "narrowreads: sliced: 7 bytes an element up, 4 back, of 32" \
                "narrowwrite: sliced: 5 bytes an element up, 1 back, of 32" \
                "condwrite: sliced: 12 bytes an element up, 4 back, of 32"; do
        n=$(grep -c "^par: $line" "$o1")
        [ "$n" = 3 ] || FAIL "$label: '$line' $n times, not 3"
    done
    grep -q "sliced:" "$o0" && FAIL "$label: a sliced run under XC_PAR_SLICE=0"
    return 0
}

legs=""
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 -H . -o "$W/wide" $F > "$W/b" 2>&1 || { FAIL "$C: does not build"; head -3 "$W/b"; continue; }
    XCC_SETTINGS_DIR="$W/s" XC_PAR=cpu "$W/wide" > "$W/cpu" 2>/dev/null
    for v in 0 1; do
        XCC_SETTINGS_DIR="$W/s$v" XC_PAR=gpu XC_PAR_SLICE=$v XC_PAR_REPORT=1 "$W/wide" > "$W/o$v" 2>&1
    done
    check "$C" "$W/cpu" "$W/o0" "$W/o1" && legs="$legs $C"
    rm -rf "$W/s" "$W/s0" "$W/s1"
done

if [ -n "$LG" ]; then
    XC1=${XC:-bin/$PLAT/xcc-xc}
    if ! ssh $SSHO "$LG" 'nvidia-smi -L' 2>/dev/null | grep -q '^GPU '; then
        echo "struct-slices: no NVIDIA card on $LG, its legs skipped"
    else
        R="struct-slices.$$"
        perl -e 'alarm 900; exec @ARGV' "$XC1" -q -A x86_64 -dynamic --no-runtime-lib -H . -O2 -o "$W/wide.x86" $F > "$W/b" 2>&1 \
            || { FAIL "x86-64: does not build"; head -3 "$W/b"; }
        if [ -f "$W/wide.x86" ] && ssh $SSHO "$LG" "rm -rf $R; mkdir -p $R" && scp $SSHO -q "$W/wide.x86" "$LG:$R/wide"; then
            ssh $SSHO "$LG" "cd $R; XCC_SETTINGS_DIR=\$PWD/s XC_PAR=cpu timeout 300 ./wide > cpu 2>&1; rm -rf s
                for g in cuda vulkan; do for v in 0 1; do
                    XCC_SETTINGS_DIR=\$PWD/s XC_PAR=gpu XC_PAR_GPU=\$g XC_PAR_SLICE=\$v XC_PAR_REPORT=1 timeout 300 ./wide > \$g\$v 2>&1; rm -rf s
                done; done" || true
            scp $SSHO -q "$LG:$R/cpu" "$LG:$R/cuda0" "$LG:$R/cuda1" "$LG:$R/vulkan0" "$LG:$R/vulkan1" "$W/" \
                || FAIL "$LG: the outputs did not come back"
            ssh $SSHO "$LG" "rm -rf $R"
            for g in cuda vulkan; do
                [ -f "$W/${g}1" ] || continue
                check "$g on $LG" "$W/cpu" "$W/${g}0" "$W/${g}1" && legs="$legs $g"
            done
        else
            FAIL "cannot reach $LG"
        fi
    fi
fi
if [ $fail = 0 ]; then
    if [ -n "$legs" ]; then echo "--- struct-slices: pass (${legs# }) ---"
    else echo "--- struct-slices: skipped (no GPU ran the blocks) ---"; fi
fi
exit $fail
