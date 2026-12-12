#!/bin/bash
# ir-layout-unsigned.sh — the IR text writes a layout's size, count and field
# offsets unsigned: a 3 GB global array (accepted: the limit is 4 GB) is
# `size=3000000000` and `array=(U8 x 3000000000)`, not a negative number, in
# the IR either compiler stage writes (#646).
#
#   bash tests/driver/ir-layout-unsigned.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
fail=0
cat > "$W/g.xc" <<'XC'
u8 big[3000000000];
i32 main(void) { big[2999999999] = (u8)1; return (i32)big[2999999999]; }
XC
want='size=3000000000 align=1 array=(U8 x 3000000000)'
if [ -x bin/$PLAT/xcc-xc ]; then
    bin/$PLAT/xcc-xc -q -H . -O0 --emit-ir -S -o /dev/null "$W/g.xc" > "$W/a.ir" 2>&1
    grep -qF "$want" "$W/a.ir" || { echo "FAIL ir-layout-unsigned (xcc-xc): $(grep -m1 'array=(U8' "$W/a.ir")"; fail=1; }
fi
if [ -x bin/$PLAT/xcc-fe ]; then
    bin/$PLAT/xcc-fe -m arm64 "$W/g.xc" -o "$W/b.ir" > /dev/null 2>&1
    grep -qF "$want" "$W/b.ir" || { echo "FAIL ir-layout-unsigned (xcc-fe): $(grep -m1 'array=(U8' "$W/b.ir")"; fail=1; }
fi
[ $fail -eq 0 ] && echo "ir-layout-unsigned: ok"
exit $fail
