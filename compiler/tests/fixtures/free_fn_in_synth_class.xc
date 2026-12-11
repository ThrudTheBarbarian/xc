// free_fn_in_synth_class.xc — a free function named like an Object method
// (`hash`), called by its bare name from code the compiler moves into a class
// of its own: a loop lifted into a par block, an explicit par block, a block
// literal. That code was written outside any class, so the name means the free
// function there, not the `hash` the made class inherits from Object (#1359:
// "'hash' takes 0 arguments; 2 given"). In a class that declares its own
// `hash`, a bare call still means the method (bug 040).
#import "Stdio.xc"
#import "Par.xc"

u32 hash(u32 a, u32 b) { return a * (u32)31 + b; }

class Keyed : Object
    {
    u32 hash(u32 a, u32 b) { return a + b + (u32)1000; }
    u32 viaBare(u32 a) { return hash(a, (u32)1); }
    }

i32 main(void)
    {
    // Function scope.
    u32 top = hash((u32)3, (u32)1);
    // A loop --par-style=auto lifts into a block.
    simd: u32* a = new u32[4096];
    for (u32 i = (u32)0; i < (u32)4096; i = i + (u32)1)
        a[i] = hash(i, (u32)2);
    u32 la = (u32)0;
    for (u32 i = (u32)0; i < (u32)4096; i = i + (u32)1)
        la = la ^ a[i];
    // An explicit par block.
    simd: u32* b = new u32[64];
    par fill
        {
        for (u32 i in 0..64)
            b[i] = hash(i, (u32)5);
        }
    // A block literal.
    block h u32(u32 x) = { return hash(x, (u32)9); }
    // A class with its own hash: the method, not the free function.
    Keyed* k = new Keyed();
    Stdio.printf("%u %u %u %u %u %u\n", top, la, a[4095], b[63], h((u32)7), k.viaBare((u32)4));
    return 0;
    }
