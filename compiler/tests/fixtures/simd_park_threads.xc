// simd_park_threads — many threads read a PARKED block at once. A block the
// par runtime keeps on a GPU is parked (no access), and the first host access
// faults into the fetch hook, which copies it back and unparks it. The other
// lanes' faults are already in flight: a lane whose fault handler took the
// runtime lock after the first lane had unparked the block found a read in a
// block that was no longer parked, and on Windows that read was taken for a
// real access violation (0xC0000005). Here the hook unparks at once, with no
// device copy to hold the others back, and LANES threads released together
// read the parked block, ROUNDS times; the program must finish with its sum.
//
//xtc-na: xt6502, m68k, arm9, wasm32 — no page-aligned blocks or fault hook there
#import "Stdio.xc"
#import "Thread.xc"
#import "Atomic.xc"

i32 _xtc_simd_park(pointer p);
void _xtc_simd_unpark(pointer p);
void _xtc_simd_on_fetch(pointer code, pointer recv);

#define LANES 16
#define ROUNDS 400
#define N (1 << 20)

class Fetch : Object
    {
    Atomic* fetches;
    i32 fetch(pointer base, i32 why)
        {
        _xtc_simd_unpark(base);
        fetches.increment();
        return (i32)1;
        }
    }

class Lane : Object
    {
    Atomic* round;
    Atomic* done;
    u32* a;
    u32 k;
    u64 sum;
    void run(void)
        {
        for (i32 r = (i32)1; r <= (i32)ROUNDS; r = r + (i32)1)
            {
            // Spin, so the lanes leave together; yield now and then, for a
            // host with fewer cores than lanes.
            u32 spins = (u32)0;
            while (round.load() < r)
                {
                spins = spins + (u32)1;
                if ((spins & (u32)4095) == (u32)0)
                    Thread.yield();
                }
            // Each lane its own page, so every lane's read faults.
            sum = sum + (u64)a[k * (u32)4096 + (u32)r];
            done.increment();
            }
        }
    }

i32 main(void)
{
    u32* a = new u32[N];                          // 4 MB: aligned, registered
    for (u32 i = (u32)0; i < (u32)N; i = i + (u32)1)
        a[i] = i;
    Fetch* f = new Fetch();
    f.fetches = new Atomic();
    callback cb i32(pointer base, i32 why) = &f.fetch;
    _xtc_simd_on_fetch((pointer)cb.code, (pointer)cb.recv);
    Atomic* round = new Atomic();
    Atomic* done = new Atomic();
    // A bound method does not keep its receiver alive: the lanes are held
    // here until every thread has been joined.
    Array* ls = new Array();
    Array* ts = new Array();
    for (u32 k = (u32)0; k < (u32)LANES; k = k + (u32)1)
    {
        Lane* l = new Lane();
        l.round = round;
        l.done = done;
        l.a = a;
        l.k = k;
        ls.add((Object*)l);
        ts.add((Object*)Thread.spawn(&l.run));
    }
    i32 parked = (i32)0;
    for (i32 r = (i32)1; r <= (i32)ROUNDS; r = r + (i32)1)
    {
        parked = parked + _xtc_simd_park((pointer)a);
        round.store(r);
        while (done.load() < r * (i32)LANES)
            Thread.yield();
    }
    u64 sum = (u64)0;
    for (u32 k = (u32)0; k < ts.count(); k = k + (u32)1)
    {
        ((Thread*)ts.get(k)).join();
        sum = sum + ((Lane*)ls.get(k)).sum;
    }
    // A lane reads k*4096 + r: the sum over lanes and rounds.
    u64 want = (u64)0;
    for (u32 k = (u32)0; k < (u32)LANES; k = k + (u32)1)
        for (u32 r = (u32)1; r <= (u32)ROUNDS; r = r + (u32)1)
            want = want + (u64)(k * (u32)4096 + r);
    Stdio.printf("parked %d, fetched %s, sum %s\n", parked,
                 f.fetches.load() >= (i32)ROUNDS ? "every round" : "too few",
                 sum == want ? "ok" : "wrong");
    delete a;
    return 0;
}
