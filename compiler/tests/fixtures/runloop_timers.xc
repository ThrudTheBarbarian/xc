//xtc-na: xt6502,m68k,arm9 — RunLoop needs a monotonic clock and a run loop
// The same timer program natively and on wasm32 (#1090): posted blocks run
// in order, then timers fire in due order, a cancelled timer never fires, a
// repeating timer ticks three times and cancels itself, the monotonic clock
// has moved on by at least the time waited, and stop() ends it. Nothing is
// printed after run(): on wasm32 run() returns at once and the page's event
// loop runs the timers after main returns.
//
// Nothing here depends on how promptly the machine runs it (#1409): each
// step after the ticks is scheduled by the one before. Natively, the timer
// thread is held off for 100 ms while two timers fall due, the later-made one
// due first, so it finds both due at one wake and must still run them in due
// order.
#use Stdio
#import "RunLoop.xc"
#import "MonotonicClock.xc"
#if !ARCH_wasm32
#import "Thread.xc"
#endif

u32 gTicks = (u32)0;
Timer* gEvery = (Timer*)0;
Timer* gNever = (Timer*)0;
i64 gStart = (i64)0;

void startTicks(void)
    {
    gEvery = RunLoop.main().every((u32)40, block void(void) {
        gTicks = gTicks + (u32)1;
        Stdio.printf("tick %ld\n", gTicks);
        if (gTicks == (u32)3)
            {
            gEvery.cancel();
            RunLoop.main().after((u32)1, block void(void) {
                i64 ms = (MonotonicClock.monotonicNanos() - gStart) / (i64)1000000;
                Stdio.printf("ticks %ld, cancelled %d, waited at least 120 ms: %d\n", gTicks, gNever.isCancelled() ? 1 : 0, ms >= (i64)120 ? 1 : 0);
                RunLoop.main().stop();
            });
            }
    });
    }

i32 main(void)
    {
    RunLoop* loop = RunLoop.main();
    gStart = MonotonicClock.monotonicNanos();
    loop.post(block void(void) { Stdio.printf("posted 1\n"); });
    loop.post(block void(void) { Stdio.printf("posted 2\n"); });
    // The first timer starts the timer thread (and on Windows asks for 1 ms
    // timer resolution), which can take tens of milliseconds: done first, so
    // the two below are made back to back.
    gNever = loop.after((u32)30, block void(void) { Stdio.printf("cancelled timer fired\n"); });
    gNever.cancel();
    loop.after((u32)80, block void(void) {
        Stdio.printf("due at 80\n");
        startTicks();
    });
    loop.after((u32)10, block void(void) { Stdio.printf("due at 10\n"); });
#if !ARCH_wasm32
    loop._lock.lock();
    Thread.sleepMs((u32)100);
    loop._lock.unlock();
#endif
    loop.run();
    return 0;
    }
