// frame.xc — what a deferred GPU run's frame copies in (#1692): each case
// checksums the arrays the host reads back, and defer-frame.sh compares the
// deferred GPU run with the same program on the CPU.
//   partial: a block writes only some elements (a condition), so the rest
//            must come back as they were: its array is copied into the frame.
//   tail:    a block writes all of an array that is shorter than its block,
//            so the block's tail past the array must come back as it was.
//   input:   an input changes between two deferred runs, from this thread
//            and from another, and each run must see the values it had.
#import "Stdio.xc"
#import "Par.xc"
#import "Thread.xc"

#define N (256 * 1024)

u32 sum(u32* p, u32 n)
{
    u32 s = 0;
    for (u32 i = 0; i < n; i++)
        s = s * (u32)31 + p[i];
    return s;
}

u32* gIn;

void rewrite(void)
{
    for (u32 i = 0; i < N; i++)
        gIn[i] = i * (u32)7 + (u32)3;
}

i32 main(void)
{
    // partial: the odd elements keep their sentinel.
    u32* a = new u32[N];
    u32* p = new u32[N];
    for (u32 i = 0; i < N; i++) { a[i] = i; p[i] = (u32)0xA5A5A5A5; }
    par frame_partial
    {
        for (u32 i in 0..N)
            if ((a[i] & (u32)1) == (u32)0)
                p[i] = a[i] * (u32)3;
    }
    Stdio.printf("partial %u %u %u\n", sum(p, N), p[1], p[2]);

    // tail: N of N + 1000 elements written; the last 1000 keep theirs.
    u32* t = new u32[N + 1000];
    for (u32 i = 0; i < N + (u32)1000; i++) t[i] = (u32)0x5A5A5A5A + i;
    par frame_tail
    {
        for (u32 i in 0..N)
            t[i] = a[i] + (u32)1;
    }
    Stdio.printf("tail %u %u %u\n", sum(t, N + (u32)1000), t[N - (u32)1], t[N + (u32)999]);

    // input: changed between deferred runs, here and from another thread.
    // The blocks read through a local (a block takes no global pointer); the
    // other thread writes the same memory through gIn.
    u32* inp = new u32[N];
    gIn = inp;
    u32* o1 = new u32[N];
    u32* o2 = new u32[N];
    u32* o3 = new u32[N];
    for (u32 i = 0; i < N; i++) inp[i] = i;
    par frame_in_one { for (u32 i in 0..N) o1[i] = inp[i] * (u32)2; }
    for (u32 i = 0; i < N; i++) inp[i] = i + (u32)100;
    par frame_in_two { for (u32 i in 0..N) o2[i] = inp[i] * (u32)2; }
    Thread* th = Thread.spawn(&rewrite);
    th.join();
    par frame_in_three { for (u32 i in 0..N) o3[i] = inp[i] * (u32)2; }
    Stdio.printf("input %u %u %u\n", sum(o1, N), sum(o2, N), sum(o3, N));
    return 0;
}
