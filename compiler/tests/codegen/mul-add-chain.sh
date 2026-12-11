#!/bin/bash
# mul-add-chain.sh — strength reduction of h*(2^k-1) + y and h*(2^k+1) + y
# when h is carried round the loop (#1321). A multiply then an add puts both
# on the recurrence; (y - h) + (h << k) leaves a shift and one add on it, and
# y - h runs beside them. `hash` must lose its multiply on arm64 and x86-64;
# `sum` multiplies a value that is not carried (acc + x*31), so its multiply
# stays. -O0 and -O2 must print the same.
#
#   bash tests/codegen/mul-add-chain.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
XC=${XC:-bin/osx/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "${W:?}"' EXIT
cat > "$W/ma.xc" <<'XC'
#import "Stdio.xc"

u32 hash(u32* a, u32 n)
{
    u32 h = 7;
    for (u32 i = 0; i < n; i++) : serial
        h = h * 31 + a[i];
    return h;
}

u64 sum(u64* a, u32 n)
{
    u64 acc = 0;
    for (u32 i = 0; i < n; i++) : serial
        acc = acc + a[i] * 31;
    return acc;
}

i32 main(void)
{
    u32 a[100];
    u64 b[100];
    for (u32 i = 0; i < 100; i++) : serial
    {
        a[i] = i * 2654435761;
        b[i] = (u64)a[i] << 7;
    }
    Stdio.printf("%u %llu\n", hash(a, 100), sum(b, 100));
    return 0;
}
XC
fail=0
# the body of function $2 in assembly file $1
body() { awk -v f="$2" '$0 ~ "^_?"f":" {on=1; next} on && /^_?[A-Za-z_][A-Za-z0-9_$]*:/ && !/^\.?L/ {exit} on' "$1"; }
for t in arm64 x86_64; do
    "$XC" -q -O2 -A $t -S -o "$W/ma.$t.s" "$W/ma.xc" || { echo "  FAIL: -S $t"; fail=1; continue; }
    case $t in arm64) mul='^[[:space:]]+(mul|madd|msub)[[:space:]]';; *) mul='^[[:space:]]+imul';; esac
    h=$(body "$W/ma.$t.s" hash | grep -cE "$mul")
    s=$(body "$W/ma.$t.s" sum | grep -cE "$mul")
    if [ "$h" = 0 ] && [ "$s" -gt 0 ]; then
        echo "  ok: $t hash has no multiply, sum keeps $s"
    else
        echo "  FAIL: $t hash multiplies $h, sum $s (want 0 and > 0)"
        fail=1
    fi
done
"$XC" -q -O0 -o "$W/m0" "$W/ma.xc" || { echo "FAIL: -O0 build"; exit 1; }
"$XC" -q -O2 -o "$W/m2" "$W/ma.xc" || { echo "FAIL: -O2 build"; exit 1; }
a=$("$W/m0"); b=$("$W/m2")
if [ -n "$a" ] && [ "$a" = "$b" ]; then
    echo "  ok: -O0 and -O2 agree ($a)"
else
    echo "  FAIL: -O0 '$a' vs -O2 '$b'"
    fail=1
fi
[ $fail = 0 ] && echo "--- mul-add-chain: pass ---" || echo "--- mul-add-chain: FAIL ---"
exit $fail
