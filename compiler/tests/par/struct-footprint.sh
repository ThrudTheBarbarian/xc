#!/bin/bash
# struct-footprint.sh — an array of structs a par block uses has a footprint
# (fp=, in the words the GPU holds the struct in), like any array: the run can
# bound it, tile it where the GPU tiles, and check it against the block's
# other arrays. tests/par/struct-footprint/weigh.xc's block reads two fields
# of a 24-byte struct (one a double) and writes an i32 array. Built for the
# host (arm64 macOS as it is, where Apple GPUs lack double; x86-64 Linux with
# -static, where no GPU loads), it has no GPU form, and must run in parallel
# on the CPU, its arrays apart, with the CPU's sum; its header carries the
# struct array's fp= word.
#
#   bash tests/par/struct-footprint.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCS=${XCS:-"bin/$PLAT/xcc-xc bin/$PLAT/xcc"}
F=tests/par/struct-footprint/weigh.xc
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) flags=() ;;
    Linux/x86_64) flags=(-static) ;;
    *) echo "struct-footprint: not arm64 macOS or x86-64 Linux, skipped"; exit 0 ;;
esac
fail=0
FAIL() { echo "FAIL struct-footprint: $*"; fail=1; }
for XC in $XCS; do
    [ -x "$XC" ] || continue
    C=$(basename "$XC")
    "$XC" -q -O2 ${flags[@]+"${flags[@]}"} -H . -o "$W/w" $F > "$W/b" 2>&1 || { FAIL "$C: does not build"; head -3 "$W/b"; continue; }
    want=$(XC_PAR=cpu "$W/w" 2>/dev/null)
    XCC_SETTINGS_DIR="$W/s" XC_PAR_REPORT=1 "$W/w" > "$W/out" 2>&1
    grep -q "^par: weigh: 1000000 items on the CPU" "$W/out" || { FAIL "$C: weigh did not run in parallel on the CPU"; grep weigh "$W/out" | head -3; }
    got=$(grep -v "^par: " "$W/out")
    [ "$got" = "$want" ] || FAIL "$C: printed '$got', the CPU '$want'"
    strings -n 3 "$W/w" | grep -q "^// xcpar cpu.* fp=1:6:0:6" || { FAIL "$C: no fp= word for the struct array"; strings -n 3 "$W/w" | grep "^// xcpar" | head -2; }
done
[ $fail = 0 ] && echo "struct-footprint: ok"
exit $fail
