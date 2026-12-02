#!/bin/bash
# cpp-contract.sh — C++ multiply-adds round as clang's (#966, #968).
#
# C and C++ fuse the multiply-adds clang marks (llvm.fmuladd), as clang does.
# tests/par/cpp-contract/contract.cpp prints a hash of the result bits of
# three functions: map(), a loop the vectoriser runs as lanes with a constant
# addend; reduce(), an inner sum of d*d + 0.01f reduced in order; orbit(), the
# scalar x*x + y*y and x*x - y*y, whose two x*x products stay apart so each
# add fuses its own. Each must equal clang++'s build: on x86-64 with -mfma
# where the CPU has FMA (xcc's FMA copies run there), elsewhere as it comes.
# Built one thread and lifted. Skipped without clang++.
#
#   bash tests/par/cpp-contract.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- cpp-contract: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/cpp-contract/contract.cpp
FMA=""
case "$(uname -m)" in
    x86_64|amd64)
        [ -r /proc/cpuinfo ] && grep -qw fma /proc/cpuinfo && FMA=-mfma
        [ -z "$FMA" ] && { echo "--- cpp-contract: skipped (x86-64 without FMA) ---"; exit 0; } ;;
esac
fail=0
clang++ -O2 $FMA -std=c++17 -o "$W/ref" "$F" || { echo "FAIL cpp-contract: clang++ does not build it"; exit 1; }
want=$("$W/ref")
for how in cpu auto; do
    if ! "$XC" -q -O3 -std=c++17 --par-style=$how -H . -o "$W/x" "$F" > "$W/b" 2>&1; then
        echo "FAIL cpp-contract ($how): does not build"; grep -v warning "$W/b" | head -3; fail=1; continue
    fi
    got=$(XC_PAR=cpu "$W/x")
    [ "$got" = "$want" ] || { echo "FAIL cpp-contract ($how): gives '$got', clang++'s '$want'"; fail=1; }
done
[ $fail = 0 ] && echo "--- cpp-contract: pass ---" || echo "--- cpp-contract: FAIL ---"
exit $fail
