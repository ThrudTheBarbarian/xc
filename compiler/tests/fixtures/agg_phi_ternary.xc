// agg_phi_ternary.xc — a struct chosen by `?:` keeps every byte (#1979). On
// x86-64 the value a `?:` joins is copied into the join's slot on each arm's
// way in, and the copy moved 8 bytes whatever the struct's size: the rest
// came from whatever the slot held before (win64 printed `10 20 0 0` for a
// 16-byte rectangle chosen by `p != nil`). Sizes 8, 12, 16 and 32, by a
// pointer comparison, a bool and a nested `?:`, and one carried round a loop.
#import "Stdio.xc"

struct R2 { i32 x; i32 y; }
struct R3 { i32 x; i32 y; i32 z; }
struct R4 { i32 x; i32 y; i32 w; i32 h; }
struct R8 { i64 a; i64 b; i64 c; i64 d; }

class V
    {
    i32 k;
    R2 two(void) { R2 r; r.x = k; r.y = k + 1; return r; }
    R3 three(void) { R3 r; r.x = k; r.y = k + 1; r.z = k + 2; return r; }
    R4 frame4(void) { R4 r; r.x = k; r.y = 20; r.w = 300; r.h = 200; return r; }
    R8 eight(void) { R8 r; r.a = (i64)k; r.b = (i64)k * 2; r.c = (i64)k * 3; r.d = (i64)k * 4; return r; }
    }

i32 main(void)
    {
    V* b = new V();
    b.k = 10;
    V* c = new V();
    c.k = 7;
    V* none = (V*)0;
    bool f = false;

    R4 a = none != (V*)0 ? c.frame4() : b.frame4();
    Stdio.printf("R4 ptr %d %d %d %d\n", a.x, a.y, a.w, a.h);
    R4 a2 = f ? c.frame4() : b.frame4();
    Stdio.printf("R4 bool %d %d %d %d\n", a2.x, a2.y, a2.w, a2.h);
    R2 t = none == (V*)0 ? b.two() : c.two();
    Stdio.printf("R2 %d %d\n", t.x, t.y);
    R3 u = none != (V*)0 ? c.three() : b.three();
    Stdio.printf("R3 %d %d %d\n", u.x, u.y, u.z);
    R8 e = none != (V*)0 ? c.eight() : (b != (V*)0 ? b.eight() : c.eight());
    Stdio.printf("R8 %ld %ld %ld %ld\n", e.a, e.b, e.c, e.d);

    R4 sum;
    sum.x = 0; sum.y = 0; sum.w = 0; sum.h = 0;
    for (i32 i = 0; i < 4; i++)
        {
        R4 r = (i % 2 == 0) ? b.frame4() : c.frame4();
        sum.x = sum.x + r.x;
        sum.w = sum.w + r.w;
        sum.h = sum.h + r.h;
        }
    Stdio.printf("loop %d %d %d\n", sum.x, sum.w, sum.h);
    return 0;
    }
