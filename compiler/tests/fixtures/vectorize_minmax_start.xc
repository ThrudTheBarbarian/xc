// vectorize_minmax_start.xc — a max or min reduction that does not start at 0.
//
// The min/max reduction vectoriser has no epilogue, so it takes a loop only
// when the trip is a whole number of vectors. It tested the bound, not the
// trip: `for (i = 1; i < 8; i++)` passed on 8 % 4 == 0 with a trip of 7, the
// second vector load read a[8], past the array, and its garbage became the
// maximum (wasm32 at -O3, where the self-hosted compiler vectorised it). A start
// that leaves whole vectors (2 to 10 is 8) is still vectorised and still right.
// Found by the fuzzer.
#import "Stdio.xc"

i32 ga[8];
i32 gb[10];
u32 gc[12];

i32 main(void)
{
    for (i16 i = (i16)0; i < (i16)8; i = i + (i16)1) { ga[i] = (i32)(i * (i16)3) - (i32)5; }
    for (i16 i = (i16)0; i < (i16)10; i = i + (i16)1) { gb[i] = (i32)50 - (i32)(i * (i16)7); }
    for (i16 i = (i16)0; i < (i16)12; i = i + (i16)1) { gc[i] = (u32)(i * (i16)5) + (u32)3; }

    i32 mx = ga[1];
    for (i16 i = (i16)1; i < (i16)8; i = i + (i16)1) { if (ga[i] > mx) { mx = ga[i]; } }
    i32 mn = gb[2];
    for (i16 i = (i16)2; i < (i16)10; i = i + (i16)1) { if (gb[i] < mn) { mn = gb[i]; } }
    u32 um = gc[3];
    for (i16 i = (i16)3; i < (i16)12; i = i + (i16)1) { if (gc[i] > um) { um = gc[i]; } }
    Stdio.printf("%ld %ld %lu\n", mx, mn, um);
    return 0;
}
