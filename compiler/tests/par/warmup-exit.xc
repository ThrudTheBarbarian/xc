// warmup-exit.xc — exits while par opens the GPU in the background (#1283).
// Argument 1: milliseconds to wait before exiting; argument 2: "x" to leave
// through Process.exit instead of returning from main. The par block never
// runs, so nothing waits for the warm-up but the exit itself.
#import "Stdio.xc"
#import "Par.xc"
#import "Thread.xc"
f32 a[1024];
i32 main(void)
    {
    if (Process.argumentCount() > (u32)5)
        {
        par q
            {
            for (u32 i in 0..1024)
                a[i] = (f32)i * 2.0;
            }
        }
    u32 ms = (u32)0;
    if (Process.argumentCount() > (u32)1)
        {
        String* s = Process.argument((u32)1);
        for (u32 k = (u32)0; k < s.byteLength(); k = k + (u32)1)
            ms = ms * (u32)10 + (u32)(s.byteAt(k) - (u8)'0');
        }
    Thread.sleepMs(ms);
    if (Process.argumentCount() > (u32)2)
        Process.exit((i32)0);
    return 0;
    }
