// par_footprint_nested.xc — footprint words (gfp=) for elements reached
// through a pointer to an element: `u32* r = &a[3 * i]; r[0] = ...;`. The
// element addresses nest and their indices add up: item i writes a3[3i] to
// a3[3i + 2], so a3's word is gfp=a3:3:0:3, and a4's, two deep, gfp=a4:4:0:4.
// An array reached through more nested addresses than are followed (a2), or
// at an index read from data (av), gets no word: the runtime then moves all
// of it. A word narrower than the elements an item touches loses writes when
// a block runs as tiles (tests/par/footprint-words.sh runs this with
// XC_PAR=all, where the arrays, each under 64 KB, are copied to the GPU and
// back by tile). Every answer must be the CPU's.
//
//xtc-na: xt6502, m68k — par has no threads there
#import "Stdio.xc"
#import "Par.xc"

#define N3 4000
#define N4 3000
#define N2 6000

u32 a3[3 * N3];
u32 a4[4 * N4];
u32 a2[2 * N2];
u32 av[3 * N3];
u32 sel[N3];

u64 sum(u32* p, u32 n)
    {
    u64 s = 0;
    for (u32 i in 0..n) s = s + (u64)p[i] * (u64)(i % 7 + 1);
    return s;
    }

i32 main(i32 argc, u8** argv)
    {
    for (u32 i in 0..N3) sel[i] = (i * 7) % 3;
    // One level: three elements an item.
    par :device(gpu)
        {
        for (u32 i in 0..N3)
            {
            u32* r = &a3[i * 3];
            r[0] = i;
            r[1] = i + 1;
            r[2] = i * 2;
            }
        }
    // Two levels: an element of a pointer to an element.
    par :device(gpu)
        {
        for (u32 i in 0..N4)
            {
            u32* p = &a4[i * 4];
            u32* q = &p[1];
            p[0] = 7;
            q[0] = i;
            q[1] = i * 3;
            q[2] = i + 5;
            }
        }
    // Six levels: deeper than the footprint follows, so no word.
    par :device(gpu)
        {
        for (u32 i in 0..N2)
            {
            a2[i * 2] = i;
            u32* p = &a2[i * 2];
            u32* q = &p[0];
            u32* r = &q[0];
            u32* s = &r[0];
            u32* t = &s[0];
            u32* u = &t[1];
            u[0] = i + 7;
            }
        }
    // An index read from data: no word for av.
    par :device(gpu)
        {
        for (u32 i in 0..N3)
            {
            u32* r = &av[i * 3];
            r[sel[i]] = i + 1;
            }
        }
    Stdio.printf("%lu %lu %lu %lu\n", sum(&a3[0], 3 * N3), sum(&a4[0], 4 * N4), sum(&a2[0], 2 * N2),
                 sum(&av[0], 3 * N3));
    return 0;
    }
