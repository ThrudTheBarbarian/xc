// Heap arrays of 64 KB or more on wasm32, for heap-span-webgpu.sh (#1541,
// #1544): the allocator records each one's extent, as the native runtimes
// do, so a par block over them knows their sizes and that they are separate
// blocks, and runs on the GPU. 150 of them (the table grows), every third
// freed and its slot allocated again (entries leave and come back), then a
// block over two struct arrays it writes and one over two float arrays.
#import "Stdio.xc"
#import "Par.xc"

#define K 150
#define M 8192

struct Pt { float x; float y; }

i32 main(void)
{
    pointer* hold = new pointer[K];
    for (u32 j in 0..K) : serial
    {
        Pt* q = new Pt[M];
        for (u32 i in 0..M) : serial { q[i].x = (float)(i % (u32)64); q[i].y = (float)j; }
        hold[j] = (pointer)q;
    }
    for (u32 j = (u32)0; j < (u32)K; j = j + (u32)3) { Pt* q = (Pt*)hold[j]; delete q; }
    for (u32 j = (u32)0; j < (u32)K; j = j + (u32)3) : serial
    {
        Pt* q = new Pt[M];
        for (u32 i in 0..M) : serial { q[i].x = (float)(i % (u32)32); q[i].y = (float)(j + (u32)1000); }
        hold[j] = (pointer)q;
    }
    Pt* a = (Pt*)hold[7];
    Pt* c = (Pt*)hold[99];
    par structs
    {
        for (u32 i in 0..M)
        {
            a[i].x = a[i].x + c[i].y;
            c[i].y = c[i].y * 2.0f + a[i].y;
        }
    }
    float* f = new float[(u32)70000];
    float* g = new float[(u32)70000];
    for (u32 i in 0..(u32)70000) : serial { f[i] = (float)(i % (u32)10); g[i] = 1.0f; }
    par floats
    {
        for (u32 i in 0..(u32)70000)
            g[i] = g[i] + f[i] * 3.0f;
    }
    double sa = 0.0; double sc = 0.0; double sg = 0.0;
    for (u32 i in 0..M) : serial { sa = sa + (double)a[i].x; sc = sc + (double)c[i].y; }
    for (u32 i in 0..(u32)70000) : serial sg = sg + (double)g[i];
    Stdio.printf("a %.1f c %.1f g %.1f\n", sa, sc, sg);
    return 0;
}
