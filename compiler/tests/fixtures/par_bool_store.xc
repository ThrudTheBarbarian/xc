// A bool stored to an integer element on the GPU: `(u8)b` is the bool itself
// in the lowering, and each kernel turns it into its 0 or 1 before the store.
// The arrays are big enough that the block goes to a GPU.
#import "Stdio.xc"
class K
{
    u8* bytes_; u32* words_; bool* flags_; i64 lo; i64 hi;
    void run(void)
    {
        u8* p = bytes_;
        u32* q = words_;
        bool* f = flags_;
        for (i64 i = lo; i < hi; i++)
            {
            p[i] = ((u8)(f[i]));
            q[i] = ((u32)(f[i]));
            }
    }
}
i32 main(void)
{
    i64 n = 100000;
    K* k = new K();
    u8* a = new u8[100000];
    u32* w = new u32[100000];
    bool* b = new bool[100000];
    for (i64 j = 0; j < n; j++) { a[j] = (u8)77; w[j] = (u32)77; b[j] = (j % 3) == 1; }
    k.bytes_ = a; k.words_ = w; k.flags_ = b; k.lo = 0; k.hi = n; k.run();
    u64 sa = 0; u64 sw = 0;
    for (i64 j = 0; j < n; j++) { sa = sa + (u64)a[j]; sw = sw + (u64)w[j]; }
    Stdio.printf("%d %d %d %d %llu %llu\n", a[0], a[1], w[0], w[1], sa, sw);
    return 0;
}
