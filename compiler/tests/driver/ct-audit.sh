#!/bin/bash
# ct-audit.sh — -Wct-audit lists each conditional branch and each memory
# access at a computed index left in a `:constantTime` function's final code
# (#1040, rule 7), on every target. A ternary whose arm loads keeps its
# branch; a plain function is never listed; without the option nothing is
# printed; both compilers' lists must be the same. Where the target's code
# shows them, a pure select leaves nothing but a branch on the CPU (arm64,
# x86-64, win64, m68k and xt6502, its comparison included, #1151), and a table
# lookup by a secret index is a computed-index access (arm64, x86-64, win64,
# m68k).
# arm9 needs an XTOS loader build in XTC_ARM9_SYSROOT, else it is skipped.
#
#   bash tests/driver/ct-audit.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
cat > "$W/au.xc" <<'XC'
#import "Stdio.xc"
u8 sbox[16] = { 99, 124, 119, 123, 242, 107, 111, 197, 48, 1, 103, 43, 254, 215, 171, 118 };
u32 pick(u32 a, u32 b, u32 k) : constantTime
{
    return k > (u32)2 ? a ^ b : a + b;
}
i32 guarded(i32* p, u32 k) : constantTime
{
    return p != (i32*)0 ? p[0] + (i32)k : -1;
}
u32 lookup(u32 x) : constantTime
{
    return (u32)sbox[x & (u32)15];
}
u32 plainLookup(u32 x)
{
    return (u32)sbox[x & (u32)15];
}
i32 main(void)
{
    i32 v = 5;
    Stdio.printf("%u %d %u %u\n", pick((u32)3, (u32)5, (u32)7), guarded(&v, (u32)2), lookup((u32)9), plainLookup((u32)9));
    return 0;
}
XC
A9=${XTC_ARM9_SYSROOT:-}
for a in arm64 x86_64 win64 m68k 6502 arm9 wasm32; do
    prev=""
    X=""
    if [ $a = arm9 ]; then
        [ -n "$A9" ] && [ -f "$A9/libc.so" ] || { echo "SKIP ct-audit (arm9): set XTC_ARM9_SYSROOT to an XTOS loader build"; continue; }
        X="-L $A9"
    fi
    case $a in arm64|x86_64|win64|m68k) sel=1 idx=1 ;; 6502) sel=1 idx=0 ;; *) sel=0 idx=0 ;; esac
    for C in xcc-xc xcc; do
        XC=bin/$PLAT/$C
        [ -x "$XC" ] || continue
        "$XC" -q -O2 -A $a $X -H . -Wct-audit -S -o "$W/$C.$a.s" "$W/au.xc" > "$W/$C.$a.err" 2>&1 \
            || { echo "FAIL ct-audit ($C $a): does not build: $(head -c 200 "$W/$C.$a.err")"; fail=1; continue; }
        list=$(grep "^xcc: ct-audit:" "$W/$C.$a.err")
        # A branch on the CPU (arm64's FEAT_DIT guard) is not one on data.
        [ $sel = 1 ] && echo "$list" | grep "ct-audit: pick:" | grep -vq "on the CPU" && { echo "FAIL ct-audit ($C $a): the pure select is listed"; echo "$list" | sed 's/^/    /'; fail=1; }
        echo "$list" | grep -q "ct-audit: guarded: conditional branch" || { echo "FAIL ct-audit ($C $a): the guarded ternary's branch is not listed"; echo "$list" | sed 's/^/    /'; fail=1; }
        [ $idx = 1 ] && ! echo "$list" | grep -q "ct-audit: lookup: memory access at a computed index" && { echo "FAIL ct-audit ($C $a): the table lookup is not listed"; echo "$list" | sed 's/^/    /'; fail=1; }
        echo "$list" | grep -q "plainLookup" && { echo "FAIL ct-audit ($C $a): a plain function is listed"; fail=1; }
        "$XC" -q -O2 -A $a $X -H . -S -o "$W/q.s" "$W/au.xc" > "$W/q.err" 2>&1
        grep -q "ct-audit" "$W/q.err" && { echo "FAIL ct-audit ($C $a): listed without -Wct-audit"; fail=1; }
        if [ -n "$prev" ] && [ "$list" != "$prev" ]; then
            echo "FAIL ct-audit ($a): the two compilers' lists differ:"; diff <(echo "$prev") <(echo "$list") | sed 's/^/    /'; fail=1
        fi
        prev=$list
    done
done
# x86-64 and win64 emit a function with SIMD clones as a dispatcher at its
# label and its bodies at `f$base:` and `f$avx2:`: each body must be listed,
# and the two compilers must list the same. ML-KEM's decapsulation gets clones.
MK=tests/fixtures/ct_mlkem.xc
if [ -f $MK ]; then
    for a in x86_64 win64; do
        prev=""
        for C in xcc-xc xcc; do
            XC=bin/$PLAT/$C
            [ -x "$XC" ] || continue
            "$XC" -q -O2 -A $a -H . -Wct-audit -S -o "$W/mk.$C.$a.s" $MK > "$W/mk.$C.$a.err" 2>&1 \
                || { echo "FAIL ct-audit ($C $a): ct_mlkem does not build"; fail=1; continue; }
            list=$(grep "^xcc: ct-audit:" "$W/mk.$C.$a.err")
            if grep -q '^decaps\$base:' "$W/mk.$C.$a.s"; then
                grep -q 'ct-audit: decaps\$base: ' <<< "$list" || { echo "FAIL ct-audit ($C $a): decaps has clones and decaps\$base is not listed"; fail=1; }
            fi
            if [ -n "$prev" ] && [ "$list" != "$prev" ]; then
                echo "FAIL ct-audit ($a, ct_mlkem): the two compilers' lists differ"; diff <(echo "$prev") <(echo "$list") | head -5 | sed 's/^/    /'; fail=1
            fi
            prev=$list
        done
    done
fi
[ "$fail" = 0 ] && echo "ct-audit: ok"
exit $fail
