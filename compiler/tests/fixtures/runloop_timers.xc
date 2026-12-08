//xtc-na: xt6502,m68k,arm9 — RunLoop needs a monotonic clock and a run loop
// The same timer program natively and on wasm32 (#1090): posted blocks run
// in order, then one-shot and repeating timers fire in time order, a
// cancelled timer never fires, a repeating timer cancels itself after three
// ticks, the monotonic clock has moved on by at least the time waited, and
// stop() ends it. Nothing is printed after run(): on wasm32 run() returns at
// once and the page's event loop runs the timers after main returns.
#use Stdio
#import "RunLoop.xc"
#import "MonotonicClock.xc"

u32 gTicks = (u32)0;
Timer* gEvery = (Timer*)0;
i64 gStart = (i64)0;

i32 main(void)
    {
    RunLoop* loop = RunLoop.main();
    gStart = MonotonicClock.monotonicNanos();
    loop.post(block void(void) { Stdio.printf("posted 1\n"); });
    loop.post(block void(void) { Stdio.printf("posted 2\n"); });
    loop.after((u32)15, block void(void) { Stdio.printf("after 15\n"); });
    loop.after((u32)60, block void(void) { Stdio.printf("after 60\n"); });
    Timer* never = loop.after((u32)30, block void(void) { Stdio.printf("cancelled timer fired\n"); });
    never.cancel();
    gEvery = loop.every((u32)40, block void(void) {
        gTicks = gTicks + (u32)1;
        Stdio.printf("tick %ld\n", gTicks);
        if (gTicks == (u32)3)
            gEvery.cancel();
    });
    loop.after((u32)200, block void(void) {
        i64 ms = (MonotonicClock.monotonicNanos() - gStart) / (i64)1000000;
        Stdio.printf("ticks %ld, cancelled %d, waited at least 200 ms: %d\n", gTicks, never.isCancelled() ? 1 : 0, ms >= (i64)200 ? 1 : 0);
        RunLoop.main().stop();
    });
    loop.run();
    return 0;
    }
