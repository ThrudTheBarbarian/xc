// The most negative value divided by -1 wraps: the quotient is the dividend
// itself and the remainder is 0, at every signed width and on every target
// (owner ruling 2026-12-01). The divisor reaches each division at run time
// (from an array the compiler cannot see through), as a constant -1, and in
// a compound assignment; both operands constant are folded by the compiler.
// Ordinary divisions next to them keep their usual results.
#import "Stdio.xc"

i8  d8[2]  = { (i8)-1, (i8)3 };
i16 d16[2] = { (i16)-1, (i16)3 };
i32 d32[2] = { (i32)-1, (i32)3 };
i64 d64[2] = { (i64)-1, (i64)3 };
u32 bad = 0;

void check(bool ok, u8* what)
{
    if (!ok) { Stdio.printf("BAD %s\n", what); bad = bad + 1; }
}

i8 div8(i8 a, u32 k) { return a / d8[k]; }
i8 rem8(i8 a, u32 k) { return a % d8[k]; }
i16 div16(i16 a, u32 k) { return a / d16[k]; }
i16 rem16(i16 a, u32 k) { return a % d16[k]; }
i32 div32(i32 a, u32 k) { return a / d32[k]; }
i32 rem32(i32 a, u32 k) { return a % d32[k]; }
i64 div64(i64 a, u32 k) { return a / d64[k]; }
i64 rem64(i64 a, u32 k) { return a % d64[k]; }

void main(void)
{
    i8 m8 = (i8)-128;
    i16 m16 = (i16)-32768;
    i32 m32 = (i32)-2147483647 - (i32)1;
    i64 m64 = (i64)-9223372036854775807 - (i64)1;

    // The divisor at run time.
    check(div8(m8, 0) == m8, "i8 /");
    check(rem8(m8, 0) == (i8)0, "i8 %");
    check(div16(m16, 0) == m16, "i16 /");
    check(rem16(m16, 0) == (i16)0, "i16 %");
    check(div32(m32, 0) == m32, "i32 /");
    check(rem32(m32, 0) == (i32)0, "i32 %");
    check(div64(m64, 0) == m64, "i64 /");
    check(rem64(m64, 0) == (i64)0, "i64 %");

    // -1 with any other dividend negates it.
    check(div32((i32)7, 0) == (i32)-7, "i32 7 / -1");
    check(rem32((i32)-7, 0) == (i32)0, "i32 -7 % -1");
    check(div64((i64)-7, 0) == (i64)7, "i64 -7 / -1");

    // Ordinary divisors are unchanged.
    check(div8(m8, 1) == (i8)-42, "i8 / 3");
    check(rem8(m8, 1) == (i8)-2, "i8 % 3");
    check(div16(m16, 1) == (i16)-10922, "i16 / 3");
    check(rem16(m16, 1) == (i16)-2, "i16 % 3");
    check(div32(m32, 1) == (i32)-715827882, "i32 / 3");
    check(rem32(m32, 1) == (i32)-2, "i32 % 3");
    check(div64(m64, 1) == (i64)-3074457345618258602, "i64 / 3");
    check(rem64(m64, 1) == (i64)-2, "i64 % 3");

    // A constant -1 divisor with a run-time dividend.
    i32 r32 = m32 + (i32)(bad);
    i64 r64 = m64 + (i64)(bad);
    check(r32 / (i32)-1 == m32, "i32 / const -1");
    check(r32 % (i32)-1 == (i32)0, "i32 % const -1");
    check(r64 / (i64)-1 == m64, "i64 / const -1");
    check(r64 % (i64)-1 == (i64)0, "i64 % const -1");

    // Compound assignment.
    i32 c32 = m32;
    c32 /= d32[0];
    check(c32 == m32, "i32 /=");
    c32 %= d32[0];
    check(c32 == (i32)0, "i32 %=");
    i64 c64 = m64;
    c64 /= d64[0];
    check(c64 == m64, "i64 /=");

    // Both operands constant: the compiler folds them the same way.
    check((i32)(-2147483647 - 1) / (i32)-1 == m32, "i32 folded /");
    check((i32)(-2147483647 - 1) % (i32)-1 == (i32)0, "i32 folded %");
    check(m64 / (i64)-1 == m64, "i64 folded /");

    // In a loop, at each goal.
    i32 sa = 0;
    i32 ss = 0;
    for (u32 i = 0; i < 4; i++) : goal(accuracy)
        sa = sa + (m32 + (i32)i) / d32[0];
    for (u32 i = 0; i < 4; i++) : goal(speed)
        ss = ss + (m32 + (i32)i) % d32[0];
    check(sa == (i32)-6, "loop accuracy");
    check(ss == (i32)0, "loop speed");

    if (bad == 0)
        Stdio.printf("signed division overflow wraps\n");
}
