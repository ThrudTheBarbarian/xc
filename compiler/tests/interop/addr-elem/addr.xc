// &a[i] handed to C (#1557): addrlib.c writes through it, and the writes
// land in the array, whatever kind it is.
#import "Stdio.xc"
#import <addrlib>

class Box
    {
    i16[] p;
    f64 d[4];
    }

i16[] g;

i32 main(void)
{
    i16[] a = new i16[100000];
    c_fill16(&a[0], 100000, 23);
    c_fill16(&a[10], 2, -4);
    i64 b[] = new i64[8];
    c_fill64(&b[0], 8, 7);
    c_fill64(&b[7], 1, -9000000000);
    i16 fx[6];
    c_fill16(&fx[0], 6, 1);
    c_fill16(&fx[5], 1, 2);
    Box* bx = new Box();
    bx.p = new i16[4];
    c_fill16(&bx.p[1], 3, 11);
    c_filld(&bx.d[0], 4, 0.5);
    c_filld(&bx.d[3], 1, 2.5);
    g = new i16[3];
    c_fill16(&g[2], 1, 99);
    Stdio.printf("%d %d %d %d\n", (i32)a[0], (i32)a[10], (i32)a[12], (i32)a[99999]);
    Stdio.printf("%ld %ld %d %d\n", b[0], b[7], (i32)fx[4], (i32)fx[5]);
    Stdio.printf("%d %d %g %g %d %d\n", (i32)bx.p[0], (i32)bx.p[3], bx.d[2], bx.d[3], (i32)g[1], (i32)g[2]);
    return 0;
}
