#!/bin/bash
# memcpy-par-style.sh — memcpy and memset are visible to a program that
# imports Foundation under every --par-style (#1526). They come from CMem.xc,
# not from the par runtime's modules, which --par-style=cpu does not bring
# in: there `memcpy` was an undeclared function.
#
#   bash tests/driver/memcpy-par-style.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
REF=${REF:-bin/$PLAT/xcc}
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/mc.xc" <<'XC'
#import "Foundation.xc"
i32 main(void)
    {
    u8 a[8]; u8 b[8];
    for (u32 i = 0; i < 8; i++) a[i] = (u8)i;
    memset(b, 0, 8);
    memcpy(b, a, 8);
    Stdio.printf("%u\n", (u32)b[7]);
    return 0;
    }
XC
fail=0
for drv in "$REF" "$XC"; do
    [ -x "$drv" ] || { echo "memcpy-par-style: no compiler at $drv"; fail=1; continue; }
    for style in auto cpu threads gpu; do
        if ! "$drv" -q -H . --par-style=$style -o "$W/mc" "$W/mc.xc" > "$W/err" 2>&1; then
            echo "FAIL $(basename "$drv") --par-style=$style: $(grep -m1 -i error "$W/err")"; fail=1; continue
        fi
        out=$("$W/mc")
        [ "$out" = 7 ] || { echo "FAIL $(basename "$drv") --par-style=$style: printed '$out'"; fail=1; }
    done
done
[ $fail = 0 ] && echo "memcpy-par-style: ok" || exit 1
