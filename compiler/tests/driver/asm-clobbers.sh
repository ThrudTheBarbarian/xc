#!/bin/bash
# asm-clobbers.sh — an asm block's `: clobbers(...)` list (#834). The fixture
# asm_clobbers runs the arm64 and x86-64 System V forms; this checks what it
# cannot:
#   - the function's prologue saves exactly the registers named (arm64 x19,
#     x20, d8; Windows x86-64 rbx, r12, rdi, xmm6) and its epilogue restores them;
#   - a name that is not a callee-saved register is a compile error naming it;
#   - an x86-64 register on arm64, an arm64 one on x86-64, and rdi or xmm6 in
#     a System V build stop the build;
#   - x28 on arm64 in a function whose frame needs it as its base stops the build;
#   - a block with no list compiles as before (no saves added);
#   - a block with a list that names a callee-saved register it leaves out is
#     warned once per register (any width's name: w21 is x21), -Wno-asm-clobbers
#     silences it, and a block with no list, or bl (a branch), is not warned.
#
#   [XCC=bin/osx/xcc-xc] bash tests/driver/asm-clobbers.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
PLAT=$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )
XCC=${XCC:-bin/$PLAT/xcc-xc}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0
no() { echo "FAIL asm-clobbers: $*"; fail=1; }

# build NAME ARGS...: compile $W/NAME.xc, output in $W/NAME.out, status returned.
build() { local n=$1; shift; "$XCC" -q -O2 -H . "$@" "$W/$n.xc" > "$W/$n.out" 2>&1; }

cat > "$W/a64.xc" <<'XC'
u64 work(u64 a)
    {
    asm {
        mov x19, #7
        mov x20, #9
        fmov d8, #1.0
    } : clobbers(x19, x20, d8)
    return a + (u64)1;
    }
i32 main(void) { return (i32)work((u64)1); }
XC
if build a64 -A arm64 -S -o "$W/a64.s"; then
    body=$(awk '/^_work:/{p=1} p{print} p&&/^ *ret/{exit}' "$W/a64.s")
    for r in 'x19, x20' 'd8'; do
        echo "$body" | grep -q "stp* $r, \[sp" || echo "$body" | grep -q "str $r, \[sp" || no "arm64: work's prologue does not save $r"
        echo "$body" | grep -q "ldp* $r, \[sp" || echo "$body" | grep -q "ldr $r, \[sp" || no "arm64: work's epilogue does not restore $r"
    done
else
    no "arm64 form does not build"; head -3 "$W/a64.out"
fi

cat > "$W/w64.xc" <<'XC'
u64 work(u64 a)
    {
    asm {
        mov rbx, 7
        mov r12, 9
        mov rdi, 3
        xorps xmm6, xmm6
    } : clobbers(rbx, r12, rdi, xmm6)
    return a + (u64)1;
    }
i32 main(void) { return (i32)work((u64)1); }
XC
if build w64 -A win64 -S -o "$W/w64.s"; then
    body=$(awk '/^work:/{p=1} p{print} p&&/^\tret/{exit}' "$W/w64.s")
    for r in rbx r12 rdi; do
        echo "$body" | grep -q "mov	\[rbp-[0-9]*\], $r" || no "win64: work's prologue does not save $r"
        echo "$body" | grep -q "mov	$r, \[rbp-[0-9]*\]" || no "win64: work's epilogue does not restore $r"
    done
    echo "$body" | grep -q "movups	\[rbp-[0-9]*\], xmm6" || no "win64: work's prologue does not save xmm6"
else
    no "win64 form does not build"; head -3 "$W/w64.out"
fi
# The same block in a System V build: rdi and xmm6 are not preserved there.
build w64 -A x86_64 --no-runtime-lib -S -o /dev/null && no "x86-64 System V accepted clobbers(rdi, xmm6)"
grep -q "System V does not preserve" "$W/w64.out" || { no "x86-64 System V: no reason given for refusing rdi/xmm6"; head -3 "$W/w64.out"; }

# Not a callee-saved register: a compile error naming it, on every target.
sed 's/clobbers(x19, x20, d8)/clobbers(x19, x0)/' "$W/a64.xc" > "$W/bad.xc"
build bad -A arm64 -S -o /dev/null && no "clobbers(x0) accepted"
grep -q "clobbers(x0): not a callee-saved register" "$W/bad.out" || { no "clobbers(x0): no error naming x0"; head -3 "$W/bad.out"; }
sed 's/clobbers(x19, x20, d8)/clobbers(x29)/' "$W/a64.xc" > "$W/fp.xc"
build fp -A arm64 -S -o /dev/null && no "clobbers(x29), the frame pointer, accepted"

# The other architecture's registers stop the build.
sed 's/clobbers(x19, x20, d8)/clobbers(rbx)/' "$W/a64.xc" > "$W/x86on64.xc"
build x86on64 -A arm64 -S -o /dev/null && no "arm64 accepted clobbers(rbx)"
sed 's/clobbers(rbx, r12, rdi, xmm6)/clobbers(x19)/' "$W/w64.xc" > "$W/a64on86.xc"
build a64on86 -A x86_64 --no-runtime-lib -S -o /dev/null && no "x86-64 accepted clobbers(x19)"

# x28 in a frame larger than 16 KB, which x28 addresses.
cat > "$W/big.xc" <<'XC'
u64 work(u64 a)
    {
    u8 buf[20000];
    buf[a] = (u8)1;
    asm {
        mov x28, #1
    } : clobbers(x28)
    return (u64)buf[a];
    }
i32 main(void) { return (i32)work((u64)1); }
XC
build big -A arm64 -S -o /dev/null && no "arm64 accepted clobbers(x28) in a frame based on x28"

# No list: no saves added.
sed 's/ : clobbers(x19, x20, d8)//' "$W/a64.xc" > "$W/plain.xc"
if build plain -A arm64 -S -o "$W/plain.s"; then
    awk '/^_work:/{p=1} p{print} p&&/^ *ret/{exit}' "$W/plain.s" | grep -qE '^ *(stp|str) (x19|x20|d8)' && no "a block with no list saved registers"
else
    no "a block with no list does not build"
fi

# The warning: x21 (named as w21, twice) and d9 (as s9) left out of a list.
cat > "$W/warn.xc" <<'XC'
u64 work(u64 a)
    {
    asm {
        mov x19, #7
        mov w21, #1
        add w21, w21, #1
        fmov s9, #1.0
        bl _abs
    } : clobbers(x19)
    asm {
        mov x22, #1
        mov x22, #0
    }
    return a + (u64)1;
    }
i32 main(void) { return (i32)work((u64)1); }
XC
build warn -A arm64 -S -o "$W/warn.s" || { no "the warning case does not build"; head -3 "$W/warn.out"; }
for r in x21 d9; do
    n=$(grep -c "names $r, a callee-saved register its clobbers list does not include" "$W/warn.out")
    [ "$n" = 1 ] || no "$n warnings for $r left out of the list, wanted 1"
done
grep -q "names x19,\|names x22,\|names rbx," "$W/warn.out" && no "a listed register, or one in a block with no list, was warned"
[ "$(grep -c 'asm-clobbers\|its clobbers list does not include' "$W/warn.out")" -le 2 ] || { no "more warnings than x21 and d9"; cat "$W/warn.out"; }
build warn -A arm64 -S -o "$W/warn.s" -Wno-asm-clobbers
grep -q "its clobbers list does not include" "$W/warn.out" && no "-Wno-asm-clobbers did not silence the warning"
# The fixture lists every register it writes: no warning.
"$XCC" -q -O2 -H . -A arm64 -S -o /dev/null tests/fixtures/asm_clobbers.xc > "$W/fx.out" 2>&1
grep -q "its clobbers list does not include" "$W/fx.out" && no "asm_clobbers was warned"

[ $fail = 0 ] && echo "asm-clobbers: ok"
exit $fail
