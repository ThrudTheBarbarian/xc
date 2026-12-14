//xtc-flags: target=arm64
//xtc-na: m68k — a 64 MB global is past the ST's 4 MB of RAM; a 64 KB copy of this program passes there
// Globals and statics whose initialiser gives only their first elements
// (#1509). The image ends with the last element given, and the rest is zero:
// a zero fill after the image, or, for a tail of 16 MB or more, zero-filled
// storage with the given elements stored at startup. Either way the
// compiler's work follows the initialiser, not the array: `big` used to fold
// a byte for every one of its 64 MB. Every tail must read back zero, and the
// storage must be writable to its end.
#import "Stdio.xc"

struct P { i32 a; i64 b; u8 c[5]; };
struct Row { u16 v[400]; };

u8 big[67108864] = { 1, 2, 3 };
u32 mid[262144] = { 7, 8 };
P ps[1000] = { { 1, 2, { 3 } }, { 4 } };
P one = { 9 };
double ds[100] = { 1.5, 2.5 };
Row grid[300] = { { { 1, 2 } }, { { 3 } } };
u8 r[20] = 0..5;

class Tab
    {
    static u16 t[50000] = { 11, 12 };
    static u32 at(u32 i)
        {
        return (u32)t[i];
        }
    }

i32 main(void)
    {
    static u8 sl[100000] = { 5, 6 };
    u64 s = 0;
    for (u32 i = 0; i < 67108864; i++)
        s += (u64)big[i];
    Stdio.printf("big %u %u %u %u %u sum %lu\n", (u32)big[0], (u32)big[1], (u32)big[2], (u32)big[3], (u32)big[67108863], s);
    big[67108863] = 9;
    Stdio.printf("big end %u\n", (u32)big[67108863]);
    Stdio.printf("mid %u %u %u %u\n", mid[0], mid[1], mid[2], mid[262143]);
    Stdio.printf("ps %d %ld %u %d %ld %u %d\n", ps[0].a, ps[0].b, (u32)ps[0].c[0], ps[1].a, ps[1].b, (u32)ps[1].c[4], ps[999].a);
    Stdio.printf("one %d %ld %u\n", one.a, one.b, (u32)one.c[2]);
    Stdio.printf("ds %g %g %g\n", ds[0], ds[1], ds[99]);
    Stdio.printf("grid %u %u %u %u %u\n", (u32)grid[0].v[0], (u32)grid[0].v[1], (u32)grid[0].v[2], (u32)grid[1].v[0], (u32)grid[299].v[399]);
    Stdio.printf("r %u %u %u\n", (u32)r[4], (u32)r[5], (u32)r[19]);
    Stdio.printf("sl %u %u %u\n", (u32)sl[0], (u32)sl[1], (u32)sl[99999]);
    Stdio.printf("tab %u %u %u\n", Tab.at(0), Tab.at(1), Tab.at(49999));
    return 0;
    }
