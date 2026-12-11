#!/bin/bash
# xmm-high-constants.sh — AVX-512 code keeps its float constants in xmm16-31
# (#24). par_perlin.xc built -march=x86-64-v4: its block's fade constants were
# read from a stack slot by the fused multiply-adds ([rbp-N]) because the
# homing pool, xmm2-15, was full (17 such reads). Each of the two compilers now
# gives a constant whose every use is a scalar add, subtract, multiply or
# divide one of xmm16-31: the block's code names a register above 15, and at
# most 3 multiply-adds still read a slot (one does: its 1.0 is also copied,
# which the rule leaves in the slot). The program assembles and links (the assembler
# refuses an xmm16-31 operand in any encoding but EVEX), and on x86-64 Linux
# it prints its expected output.
#
#   bash tests/driver/xmm-high-constants.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
SRC=tests/fixtures/par_perlin.xc
fail=0
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for c in bin/$PLAT/xcc bin/$PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    X=$(basename "$c")
    "$c" -q --par-style=cpu -A x86_64 -O2 -march=x86-64-v4 -H . -S -o "$W/$X.s" "$SRC" \
        || { echo "FAIL [$X]: no assembly"; fail=1; continue; }
    # The block's run functions: every ParImpl...$run body.
    awk '/^ParImpl[^:]*\$run:$/ {p=1; next} p && /^[A-Za-z_][A-Za-z0-9_$]*:$/ {p=0} p' "$W/$X.s" > "$W/$X.body"
    hi=$(grep -cE 'xmm(1[6-9]|2[0-9]|3[01])' "$W/$X.body")
    slot=$(grep -cE 'vfn?m(add|sub)[0-9]+s[sd][[:space:]].*\[rbp' "$W/$X.body")
    [ "$hi" -gt 0 ] || { echo "FAIL [$X]: the block names no register above xmm15"; fail=1; }
    [ "$slot" -le 3 ] || { echo "FAIL [$X]: $slot multiply-adds still read a stack slot"; fail=1; }
    "$c" -q --par-style=cpu -A x86_64 -O2 -march=x86-64-v4 -H . -o "$W/$X.bin" "$SRC" > "$W/$X.err" 2>&1 \
        || { echo "FAIL [$X]: does not assemble: $(head -c 200 "$W/$X.err")"; fail=1; continue; }
    # par_perlin prints its checksum, then two timings: the checksum must be
    # the one a build without -march (no AVX-512 code at all) prints.
    if [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] && grep -q avx512f /proc/cpuinfo; then
        "$c" -q --par-style=cpu -A x86_64 -O2 -H . -o "$W/$X.ref" "$SRC" > /dev/null 2>&1
        want=$("$W/$X.ref" | awk '{print $1; exit}')
        got=$("$W/$X.bin" | awk '{print $1; exit}')
        [ -n "$want" ] && [ "$got" = "$want" ] || { echo "FAIL [$X]: checksum '$got', want '$want'"; fail=1; }
    fi
done
[ $fail = 0 ] && echo "xmm-high-constants: ok" || echo "xmm-high-constants: FAILED"
exit $fail
