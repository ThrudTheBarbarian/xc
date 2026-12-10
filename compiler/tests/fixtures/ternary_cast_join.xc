// ternary_cast_join.xc — a ternary whose arm is a cast of a loaded value
// (#1292). On x86-64 the cast (a Trunc, a Bitcast) went through eax on its
// way to the join: `mov rax, rdi; mov edi, eax; mov eax, edi; mov ebx, eax`.
// Between two integer homes it is one move; x86-peep.sh checks the code, and
// this checks the values on every target.
#import "Stdio.xc"
#import "Foundation.xc"

class Box
    {
    Map* _m;
    i64 _wide;
    u32 _bits;
    void init(void)
        {
        _m = new Map();
        _wide = (i64)0x123456789;
        _bits = (u32)0xFFFFFFFE;
        }
    // A missing key, or the number stored for it.
    i32 find(String* k)
        {
        Object* at = _m.get((Hashable*)k);
        return at == (Object*)0 ? (i32)-1 : (i32)((Number*)at).asU32();
        }
    // A Trunc of a 64-bit field in one arm.
    u32 low(bool take)
        {
        return take ? (u32)_wide : (u32)7;
        }
    // A Bitcast of an unsigned field to signed in one arm.
    i32 signedBits(i32 pick)
        {
        return pick > (i32)0 ? (i32)_bits : pick;
        }
    }

i32 main(void)
    {
    Box* b = new Box();
    b._m.set((Hashable*)String.withCString("x"), (Object*)Number.withU32((u32)41));
    Stdio.printf("find %d %d\n", b.find(String.withCString("x")), b.find(String.withCString("y")));
    Stdio.printf("low %u %u\n", b.low(true), b.low(false));
    Stdio.printf("bits %d %d\n", b.signedBits((i32)1), b.signedBits((i32)-5));
    i32 sum = (i32)0;
    for (u32 i = (u32)0; i < (u32)10; i = i + (u32)1)
        sum = sum + (i % (u32)2 == (u32)0 ? (i32)b.low(true) : b.signedBits((i32)1));
    Stdio.printf("sum %d\n", sum);
    return 0;
    }
