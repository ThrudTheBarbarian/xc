// Blocks that use some fields of a wide struct (#146): each has a sliced
// form, one array a field it touches. Integer arithmetic, so every device
// and every form must print the same.
#import "Stdio.xc"
#import "Par.xc"
#define N 100000
struct W { i32 a; i32 b; i16 c; u8 d; u8 e; i32 f; i64 g; i32 h; }
i32 main(void)
    {
    W* ws = new W[N];
    for (u32 i = 0; i < N; i++)
        {
        ws[i].a = (i32)i; ws[i].b = (i32)(i % 7); ws[i].c = (i16)(i % 300); ws[i].d = (u8)(i % 200);
        ws[i].e = (u8)0; ws[i].f = 0; ws[i].g = (i64)i * (i64)3; ws[i].h = (i32)(i % 11);
        }
    for (u32 r = 0; r < 3; r++)
        {
        par twofields
        {
            for (u32 i in 0..N)
                ws[i].a = ws[i].a + ws[i].b * 2;
        }
        // Host writes between the blocks keep them out of one chain, and
        // must reach the next block's gather.
        ws[1].h = ws[1].h + 1;
        par narrowreads
        {
            for (u32 i in 0..N)
                ws[i].f = (i32)ws[i].c + (i32)ws[i].d;
        }
        ws[2].c = (i16)(ws[2].c + (i16)1);
        par narrowwrite
        {
            for (u32 i in 0..N)
                ws[i].e = (u8)(ws[i].a & 255);
        }
        // A host write between runs: the next run must gather it.
        ws[5].b = ws[5].b + (i32)r + 1;
        // A field written for some items alone, and not read: the items
        // skipped keep their value.
        par condwrite
        {
            for (u32 i in 0..N)
                if ((ws[i].a & 1) == 0)
                    ws[i].h = ws[i].b + 1;
        }
        ws[3].h = ws[3].h + 2;
        }
    i64 sa = 0; i64 sf = 0; i64 se = 0; i64 sg = 0;
    for (u32 i = 0; i < N; i++)
        {
        sa = sa + (i64)ws[i].a; sf = sf + (i64)ws[i].f; se = se + (i64)ws[i].e; sg = sg + ws[i].g + (i64)ws[i].h;
        }
    Stdio.printf("%lld %lld %lld %lld\n", sa, sf, se, sg);
    return 0;
    }
