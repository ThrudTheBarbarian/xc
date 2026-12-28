// pointer_step.xc — ++ and -- on a pointer move it by one element, as p + 1
// and p - 1 do (#2052): they moved it by one byte, into the middle of
// anything wider. Locals, a global, a field and an array element; u16, u32,
// u64 and a struct; both directions and both forms.
#import "Stdio.xc"

struct Pt { i32 x; i32 y; }

u64* gCursor;

class Walker
    {
    u32* at;
    }

i32 main(void)
    {
    u16* h = new u16[3];
    h[0] = (u16)1; h[1] = (u16)2; h[2] = (u16)3;
    u16* hp = h;
    hp++;
    u16 a = *hp;
    ++hp;
    u16 b = *hp;
    hp--;
    Stdio.printf("u16 %u %u %u\n", (u32)a, (u32)b, (u32)*hp);

    u32* w = new u32[4];
    for (u32 i in 0..4)
        w[i] = (u32)10 * (i + (u32)1);
    u32 s = (u32)0;
    for (u32* q = w; q != w + 4; q++)
        s = s + *q;
    u32* back = w + 3;
    u32 t = (u32)0;
    while (back != w)
        {
        t = t + *back;
        --back;
        }
    Stdio.printf("u32 %u %u\n", s, t);

    u64* z = new u64[3];
    z[0] = (u64)5; z[1] = (u64)6; z[2] = (u64)7;
    gCursor = z;
    gCursor++;
    u64 g1 = *gCursor;
    gCursor++;
    Stdio.printf("u64 %lu %lu\n", g1, *gCursor);

    Pt* pts = new Pt[3];
    pts[2].x = (i32)42;
    Pt* pp = pts;
    pp++;
    pp++;
    Stdio.printf("struct %d\n", pp.x);

    Walker* wk = new Walker();
    wk.at = w;
    wk.at++;
    u32* ptrs[2];
    ptrs[0] = w;
    ptrs[0]++;
    ptrs[0]++;
    Stdio.printf("field %u, element %u\n", *wk.at, *ptrs[0]);
    return 0;
    }
