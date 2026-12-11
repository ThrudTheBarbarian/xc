// unroll_doubling_iv.xc — a loop whose counter doubles (`s = s + s`) is not a
// counted loop with a fixed step (#1341). The variable-trip unroller took the
// counter as its own step and stepped each unrolled group by 4 * s, so the
// group ended at 5 * s instead of 16 * s and the loop counted wrong: on
// wasm32 the class-array arena's size class came out too small, an array was
// placed over its neighbour, and that neighbour was never freed. A counter
// that steps by another of the loop's carried values (`s = s + u; u = u + 1`)
// went wrong the same way.
#import "Stdio.xc"

u32 freed = 0;

class Cell : Object
    {
    u32 v;
    Cell* link;
    void dealloc(void) { freed = freed + (u32)1; }
    }

// The smallest c with 16 << c >= size.
u32 sizeClass(u32 size)
    {
    u32 c = (u32)0;
    u32 s = (u32)16;
    while (s < size)
        {
        s = s + s;
        c = c + (u32)1;
        }
    return c;
    }

// Trips of a loop whose counter steps by another carried value.
u32 triangular(u32 lim)
    {
    u32 cnt = (u32)0;
    u32 s = (u32)1;
    u32 u = (u32)1;
    while (s < lim)
        {
        cnt = cnt + (u32)1;
        s = s + u;
        u = u + (u32)1;
        }
    return cnt;
    }

Cell* make(u32 n)
    {
    Cell* cs = new Cell[n];
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        cs[i].v = i;
    return cs;
    }

i32 main(void)
    {
    u32 sizes[8];
    sizes[0] = (u32)16;
    sizes[1] = (u32)17;
    sizes[2] = (u32)56;
    sizes[3] = (u32)136;
    sizes[4] = (u32)520;
    sizes[5] = (u32)1000;
    sizes[6] = (u32)2048;
    sizes[7] = (u32)3000;
    for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
        Stdio.printf("%u -> %u\n", sizes[i], sizeClass(sizes[i]));
    for (u32 lim = (u32)1; lim <= (u32)20; lim = lim + (u32)1)
        Stdio.printf("%u ", triangular(lim));
    Stdio.printf("\n");
    // Arrays of 8, 8, 1 and 40: each assignment frees the array before.
    Cell* b = nil;
    b = make((u32)8);
    b = make((u32)8);
    b = make((u32)1);
    b = make((u32)40);
    Stdio.printf("freed %u\n", freed);
    return 0;
    }
