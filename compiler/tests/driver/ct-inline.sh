#!/bin/bash
# ct-inline.sh — a `:constantTime` function is inlined only into another
# `:constantTime` function (#1040, rule 5). At -O2 a plain caller of a small
# annotated function keeps the call, while the same function without the
# annotation is inlined (the control), and an annotated caller inlines it.
# The function's IR carries `timing: constant`. Both compilers.
#
#   bash tests/driver/ct-inline.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/ct.xc" <<'XC'
#import "Stdio.xc"
u32 pickCt(u32 a, u32 b, u32 bit) : constantTime
{
    u32 m = (u32)0 - (bit & (u32)1);
    return (a & m) | (b & ~m);
}
u32 pickPlain(u32 a, u32 b, u32 bit)
{
    u32 m = (u32)0 - (bit & (u32)1);
    return (a & m) | (b & ~m);
}
u32 plainCaller(u32 a, u32 b, u32 bit)
{
    return pickCt(a, b, bit) + pickPlain(b, a, bit);
}
u32 ctCaller(u32 a, u32 b, u32 bit) : constantTime
{
    return pickCt(a, b, bit) ^ (u32)1;
}
i32 main(void)
{
    Stdio.printf("%u %u\n", plainCaller((u32)3, (u32)5, (u32)1), ctCaller((u32)3, (u32)5, (u32)0));
    return 0;
}
XC
# The body of one function in an arm64 listing: from its label to the next
# global label.
body() { awk -v f="_$2:" '$0 == f {p = 1; next} p && /^_[A-Za-z0-9_$]+:$/ {exit} p' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -A arm64 -H . -S -o "$W/$C.s" "$W/ct.xc" > "$W/$C.err" 2>&1 \
        || { echo "FAIL ct-inline ($C): does not build: $(head -c 200 "$W/$C.err")"; fail=1; continue; }
    grep -qi "unknown annotation" "$W/$C.err" && { echo "FAIL ct-inline ($C): :constantTime is an unknown annotation"; fail=1; }
    # The plain callers' code, wherever it ends up: plainCaller is usually
    # inlined into main and dropped.
    pc="$(body "$W/$C.s" plainCaller)$(body "$W/$C.s" main)"
    echo "$pc" | grep -Eq "bl[[:space:]]+_pickCt\b" || { echo "FAIL ct-inline ($C): a plain caller inlined the :constantTime function"; fail=1; }
    echo "$pc" | grep -Eq "bl[[:space:]]+_ctCaller\b" || { echo "FAIL ct-inline ($C): main inlined the :constantTime ctCaller"; fail=1; }
    echo "$pc" | grep -Eq "bl[[:space:]]+_pickPlain\b" && { echo "FAIL ct-inline ($C): the control (no annotation) was not inlined, so the test proves nothing"; fail=1; }
    body "$W/$C.s" ctCaller | grep -Eq "bl[[:space:]]+_pickCt\b" && { echo "FAIL ct-inline ($C): a :constantTime caller did not inline the :constantTime function"; fail=1; }
    "$XC" -q -O2 -H . -o "$W/$C.bin" "$W/ct.xc" > /dev/null 2>&1 && got=$("$W/$C.bin")
    [ "${got:-}" = "8 4" ] || { echo "FAIL ct-inline ($C): printed '${got:-}', want '8 4'"; fail=1; }
done
# The IR attribute, as the front end prints it.
if [ -x "bin/$PLAT/xcc-fe" ]; then
    "bin/$PLAT/xcc-fe" -m arm64 -H . "$W/ct.xc" -o "$W/ct.ir" > /dev/null 2>&1
    # The functions that carry it, by name: this file's must be exactly
    # pickCt and ctCaller. The library's own (Memory's wipes and compare,
    # which a program importing Stdio sees through Data and String) carry it
    # too, rightly, and are not this test's.
    got=$(awk '/^  function /{f=$2; sub(/\(.*/, "", f)} /timing: constant/{print f}' "$W/ct.ir" 2>/dev/null \
        | grep -Ex 'pickCt|pickPlain|plainCaller|ctCaller' | sort | tr '\n' ' ')
    [ "$got" = "ctCaller pickCt " ] || { echo "FAIL ct-inline: 'timing: constant' on '$got', want 'ctCaller pickCt '"; fail=1; }
fi
[ "$fail" = 0 ] && echo "ct-inline: ok"
exit $fail
