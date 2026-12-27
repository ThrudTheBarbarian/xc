// fixed_convert_loop.xc — an integer converted to float and divided by a power
// of two, `(f64)w / 2.0`, inside a loop, where w is set before the loop and
// used nowhere else in it (#1986). arm64 emits the pair as one fixed-point
// convert (`scvtf d, w, #k`) at the divide; w must stay in its register until
// then, not just until the convert, which the loop's invariant hoisting puts
// before the loop. Signed and unsigned sources, i32 and i64, f64 and f32, and
// divisors 2, 4, 8 and 1024.
#import <Stdio.xc>
i32 gDark = (i32)0;
class P : Object
    {
    static i32 off(void) { if (gDark != (i32)0) { Stdio.printf("off\n"); gDark = gDark + (i32)1; } return (i32)5; }
    static i32 lamp(i32 l) { if (gDark != (i32)0) { Stdio.printf("lamp\n"); gDark = gDark + l; } return l == (i32)0 ? (i32)0x34C759 : l == (i32)1 ? (i32)0xFFB800 : (i32)0xFF3B30; }
    static void box(Object* g, i32 a, i32 b) { Stdio.printf("%d %d:", a, b); gDark = gDark * b; }
    static void ell(Object* g, f64 cx, f64 cy, f64 r, f64 q, i32 a, i32 b, i32 c, i32 d) { Stdio.printf(" %d,%d", (i32)(cx * 16.0), (i32)(cy * 16.0)); gDark = gDark * a; }
    static void disc(Object* g, f64 cx, f64 cy, f64 r, i32 c) { P.ell(g, cx, cy, r, r, (c >> (i32)16) & (i32)255, (c >> (i32)8) & (i32)255, c & (i32)255, (i32)255); }
    static i32 wide(i32 h) { i32 w = (h * (i32)36) / (i32)100; return w < (i32)7 ? (i32)7 : w; }

    // The reported shape: i32 to f64, divided by 2.
    static void lights(Object* g, i32 x, i32 y, i32 h, i32 level, i32 housing)
        {
        i32 w = P.wide(h);
        P.box(g, w / (i32)2, housing);
        i32 step = h / (i32)3;
        i32 rad = (w * (i32)40) / (i32)100;
        if (rad > (step * (i32)42) / (i32)100) rad = (step * (i32)42) / (i32)100;
        if (rad < (i32)2) rad = (i32)2;
        for (i32 i = 0; i < 3; i = i + 1)
            {
            i32 lamp = (i32)2 - i;
            i32 c = lamp == level ? P.lamp(lamp) : P.off();
            P.disc(g, (f64)x + (f64)w / 2.0, (f64)(y + step * i) + (f64)step / 2.0, (f64)rad, c);
            }
        Stdio.printf("\n");
        }

    // u32 to f64, divided by 8.
    static void lightsU(Object* g, i32 x, i32 y, i32 h, i32 level, i32 housing)
        {
        u32 w = (u32)P.wide(h);
        P.box(g, (i32)(w / (u32)2), housing);
        i32 step = h / (i32)3;
        i32 rad = ((i32)w * (i32)40) / (i32)100;
        if (rad < (i32)2) rad = (i32)2;
        for (i32 i = 0; i < 3; i = i + 1)
            {
            i32 lamp = (i32)2 - i;
            i32 c = lamp == level ? P.lamp(lamp) : P.off();
            P.disc(g, (f64)x + (f64)w / 8.0, (f64)(y + step * i) + (f64)step / 4.0, (f64)rad, c);
            }
        Stdio.printf("\n");
        }

    // i64 to f64, divided by 1024.
    static void lightsL(Object* g, i32 x, i32 y, i32 h, i32 level, i32 housing)
        {
        i64 w = (i64)P.wide(h) * (i64)4096;
        P.box(g, (i32)(w / (i64)4096), housing);
        i32 step = h / (i32)3;
        i32 rad = (i32)(w / (i64)8192);
        if (rad < (i32)2) rad = (i32)2;
        for (i32 i = 0; i < 3; i = i + 1)
            {
            i32 lamp = (i32)2 - i;
            i32 c = lamp == level ? P.lamp(lamp) : P.off();
            P.disc(g, (f64)x + (f64)w / 1024.0, (f64)(y + step * i) + (f64)step / 2.0, (f64)rad, c);
            }
        Stdio.printf("\n");
        }

    // i32 to f32, divided by 4.
    static void lightsF(Object* g, i32 x, i32 y, i32 h, i32 level, i32 housing)
        {
        i32 w = P.wide(h);
        P.box(g, w / (i32)2, housing);
        i32 step = h / (i32)3;
        i32 rad = (w * (i32)40) / (i32)100;
        if (rad < (i32)2) rad = (i32)2;
        for (i32 i = 0; i < 3; i = i + 1)
            {
            i32 lamp = (i32)2 - i;
            i32 c = lamp == level ? P.lamp(lamp) : P.off();
            f32 half = (f32)w / (f32)4.0;
            P.disc(g, (f64)x + (f64)half, (f64)(y + step * i) + (f64)step / 2.0, (f64)rad, c);
            }
        Stdio.printf("\n");
        }
    }
i32 main(i32 argc, u8** argv)
    {
    P.lights((Object*)0, argc * (i32)10, (i32)20, argc * (i32)48, (i32)1, (i32)3);
    P.lightsU((Object*)0, argc * (i32)10, (i32)20, argc * (i32)48, (i32)1, (i32)3);
    P.lightsL((Object*)0, argc * (i32)10, (i32)20, argc * (i32)48, (i32)1, (i32)3);
    P.lightsF((Object*)0, argc * (i32)10, (i32)20, argc * (i32)48, (i32)1, (i32)3);
    return (i32)0;
    }
