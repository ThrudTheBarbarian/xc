#!/bin/bash
# bool-store.sh — a bool stored to an integer element in a GPU kernel.
# `(u8)b` and `(u32)b` of a bool are the bool itself in the lowering, so the
# kernel's store gets a bool value. Each GPU form turns it into its 0 or 1
# first: SPIR-V had OpUConvert of a bool (invalid; a Vulkan driver left the
# bytes as they were), and WGSL had `b & 0xffu` (which WebGPU rejects).
# tests/fixtures/par_bool_store.xc stores both, over arrays big enough to go
# to a GPU; every device gives the CPU's answer. The WGSL of a wasm32 build
# applies `&` to no bool. Both compilers' builds are checked.
#
#   bash tests/par/bool-store.sh
set -u
export XC_PAR_REMOTE=none
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/fixtures/par_bool_store.xc
want=$(cat tests/fixtures/par_bool_store.expected.out)
fail=0
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -H . -o "$W/s.$C" "$F" > "$W/b.$C" 2>&1 || { echo "FAIL bool-store ($C): no build: $(head -c 300 "$W/b.$C")"; fail=1; continue; }
    runs="cpu gpu"
    [ "$PLAT" = linux ] && runs="cpu gpu cuda vulkan"
    for r in $runs; do
        case $r in
            cuda|vulkan) env="XC_PAR=gpu XC_PAR_GPU=$r" ;;
            *) env="XC_PAR=$r" ;;
        esac
        mkdir -p "$W/st.$r"
        got=$(env $env XCC_SETTINGS_DIR="$W/st.$r" "$W/s.$C" 2> "$W/e" | grep -v '^par:')
        [ "$got" = "$want" ] || { echo "FAIL bool-store ($C, $r): '$got', wanted '$want'"; head -3 "$W/e"; fail=1; }
    done
    "$XC" -q -O2 -H . -A wasm32 -o "$W/w.$C.wasm" "$F" > "$W/wb.$C" 2>&1 || { echo "FAIL bool-store ($C): no wasm32 build: $(head -c 300 "$W/wb.$C")"; fail=1; continue; }
    strings -n 4 "$W/w.$C.wasm" > "$W/w.$C.txt"
    grep -q 'atomicOr' "$W/w.$C.txt" || { echo "FAIL bool-store ($C): no WGSL kernel in the wasm32 build"; fail=1; }
    for v in $(sed -n 's/^ *var \([a-z0-9_]*\): bool;$/\1/p' "$W/w.$C.txt" | sort -u); do
        if grep -qE "[(]$v & " "$W/w.$C.txt"; then
            echo "FAIL bool-store ($C): WGSL applies & to the bool $v:"; grep -E "[(]$v & " "$W/w.$C.txt" | head -2; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "--- bool-store: ok ---"
exit $fail
