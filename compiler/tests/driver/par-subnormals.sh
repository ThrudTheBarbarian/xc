#!/bin/bash
# par-subnormals.sh — an accuracy-goal block computing in float gives the
# CPU's bits on whichever device runs it, subnormals included (#2118 part
# 4). An Apple GPU flushes float subnormals to zero, so such a block does
# not run on Metal; through Vulkan it asks to keep them (DenormPreserve),
# and a device that cannot is not given it. tests/driver/par-subnormals/
# elem.xc runs with XC_PAR=gpu and XC_PAR=cpu (a second block's only float
# operation is a comparison); every operation must match
# the serial loop's bits, and the report says where the block ran.
#
#   bash tests/driver/par-subnormals.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
perl -e 'alarm 600; exec @ARGV' "$XC" -q -O2 -H . -o "$W/elem" tests/driver/par-subnormals/elem.xc > "$W/build" 2>&1 \
    || { echo "FAIL par-subnormals: elem.xc does not build"; head -3 "$W/build"; exit 1; }
for dev in gpu cpu; do
    XC_PAR=$dev perl -e 'alarm 300; exec @ARGV' "$W/elem" > "$W/$dev" 2>/dev/null
    [ "$(grep -c '^[a-z]* [0-9]*$' "$W/$dev")" -eq 5 ] || { echo "FAIL par-subnormals: XC_PAR=$dev printed"; head -6 "$W/$dev"; fail=1; continue; }
    if grep -q '^[a-z]* [1-9]' "$W/$dev"; then
        echo "FAIL par-subnormals: XC_PAR=$dev ($(grep 'ran on' "$W/$dev" | sed 's/sub ran on //' | tr '\n' ' ')) differs from the CPU:"
        grep '^[a-z]* [1-9]' "$W/$dev" | sed 's/^/    /'; fail=1
    fi
done
# On macOS the block must not have taken the GPU: Metal flushes subnormals.
if [ "$(uname -s)" = Darwin ] && grep -q 'ran on metal' "$W/gpu"; then
    echo "FAIL par-subnormals: a block ran on Metal, which flushes float subnormals:"; grep 'ran on metal' "$W/gpu" | sed 's/^/    /'; fail=1
fi
# The compiler says why the block stays off an Apple GPU.
if [ "$(uname -s)" = Darwin ] && ! grep -q 'Apple GPU flushes float values below the normal range' "$W/build"; then
    echo "FAIL par-subnormals: no warning that the block stays off the Apple GPU"; head -3 "$W/build"; fail=1
fi
[ $fail = 0 ] && echo "par-subnormals: ok ($(grep 'ran on' "$W/gpu" | sed 's/ ran on /: /' | tr '\n' ' '))"
exit $fail
