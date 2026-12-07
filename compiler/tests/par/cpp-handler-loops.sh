#!/bin/bash
# cpp-handler-loops.sh — C++ functions with exception handlers go through
# LICM and the vectoriser (#1034). tests/par/cpp-handler-loops/loops.cpp has
# a loop entered from an invoke's normal edge, a loop with a try and catch
# inside it (its landing pad in the body, beside an invariant load), and
# loops beside a destructor that runs on unwinding; each is run with and
# without exceptions thrown. Built plain and with --par-style=auto (on the
# CPU and the GPU), it must give clang++'s output, and finish. Skipped
# without clang++.
#
#   bash tests/par/cpp-handler-loops.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
if ! clang++ --version >/dev/null 2>&1; then echo "--- cpp-handler-loops: skipped (no clang++) ---"; exit 0; fi
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
F=tests/par/cpp-handler-loops/loops.cpp
fail=0
clang++ -O2 -o "$W/ref" "$F" || { echo "FAIL cpp-handler-loops: clang++ does not build loops.cpp"; exit 1; }
want=$("$W/ref")
for ps in cpu auto; do
    "$XC" -q -O3 --par-style=$ps -H . -o "$W/t.$ps" "$F" > "$W/b.$ps" 2>&1 \
        || { echo "FAIL cpp-handler-loops: does not build (--par-style=$ps)"; grep -v warning "$W/b.$ps" | head -3; fail=1; continue; }
    got=$(timeout 60 "$W/t.$ps" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL cpp-handler-loops: --par-style=$ps: want $want, got $got"; fail=1; }
done
if [ -x "$W/t.auto" ]; then
    got=$(XC_PAR=gpu timeout 60 "$W/t.auto" 2>&1)
    [ "$got" = "$want" ] || { echo "FAIL cpp-handler-loops: on the GPU: want $want, got $got"; fail=1; }
fi
[ $fail = 0 ] && echo "--- cpp-handler-loops: ok ---"
exit $fail
