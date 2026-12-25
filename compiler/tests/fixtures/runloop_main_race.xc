//xtc-flags: target=arm64
//xtc-na: wasm32,xt6502,m68k,arm9 — RunLoop needs threads and a monotonic clock
// Several threads make the first call to RunLoop.main() at once, as a
// worker's reply can while the main thread is on its way to run(): every
// one of them must get the same loop, or a block posted to one is never run
// by the other. Afterwards a block posted from another thread reaches the
// loop the main thread runs.
#use Stdio
#import "RunLoop.xc"
#import "Atomic.xc"

Atomic* gGo = (Atomic*)0;
Atomic* gReady = (Atomic*)0;

class Racer
    {
    RunLoop* got;
    void run(void)
        {
        gReady.increment();
        while (gGo.load() == (i32)0)
            {
            }
        got = RunLoop.main();
        }
    }

class Poster
    {
    void run(void)
        {
        RunLoop.main().post(block void(void) {
            Stdio.printf("posted block ran\n");
            RunLoop.main().stop();
            });
        }
    }

i32 main(void)
    {
    gGo = new Atomic();
    gReady = new Atomic();
    Array* racers = new Array();
    Array* threads = new Array();
    for (u32 i = (u32)0; i < (u32)8; i++)
        {
        Racer* r = new Racer();
        racers.add((Object*)r);
        threads.add((Object*)Thread.spawn(&r.run));
        }
    while (gReady.load() < (i32)8)
        Thread.yield();
    gGo.store((i32)1);
    RunLoop* mine = RunLoop.main();
    for (u32 i = (u32)0; i < threads.count(); i++)
        ((Thread*)threads.get(i)).join();
    u32 same = (u32)0;
    for (u32 i = (u32)0; i < racers.count(); i++)
        if (((Racer*)racers.get(i)).got == mine)
            same++;
    Stdio.printf("same loop: %ld of 8\n", same);
    Poster* p = new Poster();
    Thread* t = Thread.spawn(&p.run);
    mine.run();
    t.join();
    Stdio.printf("stopped\n");
    return 0;
    }
