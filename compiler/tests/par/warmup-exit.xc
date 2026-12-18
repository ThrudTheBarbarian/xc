// warmup-exit.xc — exits while par opens the GPU in the background (#1283).
// Argument 1: milliseconds to wait before exiting; argument 2: how to end:
// "x" leaves through Process.exit instead of returning from main, "z" divides
// by zero (a run-time error, status 70, that waits for nothing), "f" writes
// and reads a file of its own a hundred times first, while the warm-up thread
// reads the settings (#1709). Six arguments or more run the par block, which
// uses the settings store; with fewer it never runs, so nothing waits for the
// warm-up but the exit itself.
#import "Stdio.xc"
#import "Par.xc"
#import "Thread.xc"
#import "Files.xc"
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
    u8 how = (u8)0;
    if (Process.argumentCount() > (u32)2)
        how = Process.argument((u32)2).byteAt((u32)0);
    if (how == (u8)'z')
        {
        i32 d = (i32)Process.argumentCount() - (i32)3;
        Stdio.printf("%d\n", (i32)7 / d);
        }
    if (how == (u8)'f')
        {
        String* p = String.withCString("warmup-exit.tmp");
        for (u32 k = (u32)0; k < (u32)100; k = k + (u32)1)
            {
            String* t = String.withFormat("pass %u\n", k);
            Files.writeText(p, t);
            String* r = Files.readText(p);
            if (r == (String*)0 || !r.equals(t))
                {
                Stdio.printf("pass %u read back wrong\n", k);
                return 1;
                }
            }
        }
    Thread.sleepMs(ms);
    if (how == (u8)'x')
        Process.exit((i32)0);
    return 0;
    }
