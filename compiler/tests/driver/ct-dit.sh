#!/bin/bash
# ct-dit.sh — a `:constantTime` function runs with FEAT_DIT, data independent
# timing, on arm64 (#1040, rule 6). Its prologue saves the caller's PSTATE.DIT
# and sets it, and its epilogue puts it back, each only where the runtime's
# start found the feature (__xt_has_dit); a plain function has neither. Both
# compilers' listings; on an arm64 host the program runs (with DIT where the
# CPU has it: a write without the feature would fault), a constant-time
# function calling another included.
#
#   bash tests/driver/ct-dit.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/dit.xc" <<'XC'
#import "Stdio.xc"
u32 inner(u32 a, u32 b) : constantTime
{
    u32 m = (u32)0 - (b & (u32)1);
    return (a & m) | (b & ~m);
}
u32 outer(u32 a, u32 b) : constantTime
{
    return inner(a, b) ^ (a + b);
}
u32 plain(u32 a, u32 b)
{
    return a * b + (u32)1;
}
i32 main(void)
{
    u32 s = (u32)0;
    for (u32 i in 0..10)
        s = s * (u32)31 + outer(i, i + (u32)3) + plain(i, (u32)2) + inner((u32)7, i);
    Stdio.printf("%u\n", s);
    return 0;
}
XC
body() { awk -v f="_$2:" '$0 == f {p = 1; next} p && /^_[A-Za-z0-9_$]+:$/ {exit} p' "$1"; }
for C in xcc-xc xcc; do
    XC=bin/$PLAT/$C
    [ -x "$XC" ] || continue
    "$XC" -q -O2 -A arm64 -H . -S -o "$W/$C.s" "$W/dit.xc" > "$W/e" 2>&1 \
        || { echo "FAIL ct-dit ($C): does not build: $(head -c 200 "$W/e")"; fail=1; continue; }
    for f in inner outer; do
        b=$(body "$W/$C.s" $f)
        for want in "___xt_has_dit" "mrs x16, DIT" "msr DIT, #1" "msr DIT, x16"; do
            echo "$b" | grep -qF "$want" || { echo "FAIL ct-dit ($C): $f has no '$want'"; fail=1; }
        done
    done
    body "$W/$C.s" plain | grep -q "DIT" && { echo "FAIL ct-dit ($C): the plain function touches DIT"; fail=1; }
    if [ "$(uname -m)" = arm64 ] || [ "$(uname -m)" = aarch64 ]; then
        "$XC" -q -O2 -H . -o "$W/$C.bin" "$W/dit.xc" > "$W/e" 2>&1 || { echo "FAIL ct-dit ($C): no program: $(head -c 200 "$W/e")"; fail=1; continue; }
        got=$("$W/$C.bin"); rc=$?
        [ $rc = 0 ] && [ "$got" = "1037213991" ] || { echo "FAIL ct-dit ($C): rc=$rc printed '$got', want '1037213991'"; fail=1; }
    fi
done
[ "$fail" = 0 ] && echo "ct-dit: ok"
exit $fail
