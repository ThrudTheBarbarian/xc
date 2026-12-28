#!/bin/bash
# bounds-end.sh — under -fbounds-check, an address formed one past the end is
# allowed and anything further out, or a read through it, still stops the
# program (#1999). Both levels, a heap array and a fixed-size global; the
# host target.
#
#   bash tests/driver/bounds-end.sh        (XC= another driver)
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XC=${XC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/e.xc" <<'XC'
#import "Foundation.xc"
u8 g[8];
i32 main(i32 argc, u8** argv)
    {
    u8* h = new u8[10];
    u32 k = (argc > 0 ? (u32)1 : (u32)0) * (u32)10;     // 10, unknown to the compiler
    u8* e1 = h + (u32)10;
    u8* e2 = &h[10];
    u8* e3 = &g[8];
    String* s = String.withBytes(h + (u32)10, (u32)0);
    Stdio.printf("formed %u\n", s.byteLength());
    u8 c = (u8)0;
    if (argc == 2)
        e1 = h + (k + (u32)1);
    if (argc == 3)
        c = *(h + k);
    if (argc == 4)
        c = h[k];
    if (argc == 5)
        e3 = &g[k - (u32)1];
    Stdio.printf("not reached %u\n", (u32)c);
    return 0;
    }
XC
for lvl in -fbounds-check -fbounds-check=light; do
    "$XC" -q --par-style=cpu -O2 $lvl -H . -o "$W/e" "$W/e.xc" > "$W/b.out" 2>&1 \
        || { echo "FAIL bounds-end $lvl: does not build"; head -3 "$W/b.out"; fail=1; continue; }
    got=$("$W/e" < /dev/null 2>&1 | head -1)
    [ "$got" = "formed 0" ] || { echo "FAIL bounds-end $lvl: the end addresses stop the program: '$got'"; fail=1; }
    # 2: h + 11; 3: *(h + 10); 4: h[10]; 5: &g[9]
    for n in 2 3 4 5; do
        args=""; for i in $(seq 2 $n); do args="$args x"; done
        "$W/e" $args < /dev/null > "$W/r.out" 2>&1; rc=$?
        if [ $rc = 0 ] || grep -q 'not reached' "$W/r.out"; then
            echo "FAIL bounds-end $lvl: case $n ran on (exit $rc)"; fail=1
        fi
    done
done
[ $fail = 0 ] && echo "--- bounds-end: pass ---" || echo "--- bounds-end: FAIL ---"
exit $fail
