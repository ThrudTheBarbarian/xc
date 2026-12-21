// app.xc — entries from the event loop while main never stops working
// (#1811): main starts a timer and a fetch, then runs a par block over and
// over (each run a GPU wait under WebGPU) until both answers have come, which
// must happen between its runs, since main does not return until they have.
// Each answer runs a par block of its own, which must reach the GPU too, and
// must come at the end of one of main's blocks, never in the middle: main's
// block is then whole (the answer checks it). Served page: XCC_TEST_BASE is
// the URL of words.txt.
#use Stdio
#import "Par.xc"
#import "RunLoop.xc"
#import "Url.xc"

u32 N = (u32)65536;
f32* gMain;
f32* gCb;
bool gTimer = false;
bool gFetch = false;
u32 gRuns = (u32)0;

// Main's block of run gRuns is whole.
bool mainWhole(void)
    {
    f32 k = (f32)(gRuns % (u32)7);
    for (u32 i = (u32)0; i < N; i = i + (u32)4093)
        if (gMain[i] != (f32)i + k)
            return false;
    return gMain[N - (u32)1] == (f32)(N - (u32)1) + k;
    }

f32 callbackBlock(f32 k)
    {
    f32* c = gCb;
    par in_callback
        {
        for (u32 i in 0..N)
            c[i] = (f32)i * k;
        }
    return c[N - (u32)1];
    }

String* gBase = (String*)0;

i32 main(void)
    {
    gMain = new f32[N];
    gCb = new f32[N];
    gBase = Platform.env(String.withCString("XCC_TEST_BASE"));
    RunLoop.main().after((u32)30, block void(void) {
        bool whole = mainWhole();
        Stdio.printf("timer: %d, main's block whole: %s\n", (i32)callbackBlock(2.0f), whole ? "yes" : "no");
        gTimer = true;
        });
    Url.withString(gBase).fetch(block void(u32 status, String* body) {
        bool whole = mainWhole();
        Stdio.printf("fetch: %u %s %d, main's block whole: %s\n", status, body == 0 ? "-" : body.cString(),
                     (i32)callbackBlock(3.0f), whole ? "yes" : "no");
        gFetch = true;
        });
    f32* m = gMain;
    u32 limit = (u32)20000;
    while (!(gTimer && gFetch) && gRuns < limit)
        {
        f32 k = (f32)(gRuns % (u32)7);
        par in_main
            {
            for (u32 i in 0..N)
                m[i] = (f32)i + k;
            }
        if (m[N - (u32)1] != (f32)(N - (u32)1) + k)
            Stdio.printf("main: block %u wrong\n", gRuns);
        gRuns = gRuns + (u32)1;
        }
    Stdio.printf("both answered while main ran: %s\n", gTimer && gFetch ? "yes" : "no");
    return 0;
    }
