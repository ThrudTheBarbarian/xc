// app.xc — a program that waits on the loader's ring in worker mode (as a
// run loop built on it does), with a Url.fetch and a Bundle fetch in flight:
// both must complete while it waits. The page does the asynchronous work
// for a worker (#1769 follow-up); before, the worker's own Promises never
// settled while it waited, and it hung. run.sh loads it in one browser
// profile: from the server, then the Bundle resource from IndexedDB, then
// with the page's size cap below the resources' sizes (both fail, at once).
#use Stdio
#import "Bundle.xc"

extern i32 _xt_ring_wait(i32 timeoutMs);
extern i32 _xt_ring_read(i32* ev8);

u32 gLeft = 0;

i32 main(void)
    {
    Bundle* b = Bundle.main();
    b.setIdentifier(String.withCString("xcc-worker-io-test"));
    gLeft = 3;
    Url.withCString("hello.txt").fetch(block void(u32 status, String* body) {
        Stdio.printf("fetch: %u %u\n", status, body == (String*)0 ? (u32)0 : body.byteLength());
        gLeft = gLeft - 1;
        });
    Url.withCString("missing.txt").fetch(block void(u32 status, String* body) {
        Stdio.printf("missing: %u\n", status);
        gLeft = gLeft - 1;
        });
    b.dataForResourceWithSourceUrl(String.withCString("words"), String.withCString("txt"),
        String.withCString("words.txt"),
        block void(u32 status, Data* d) {
            Stdio.printf("bundle: %u %u\n", status, d == (Data*)0 ? (u32)0 : d.length());
            gLeft = gLeft - 1;
            });
    i32 ev[8];
    u32 waits = 0;
    while (gLeft > (u32)0 && waits < (u32)20)
        {
        _xt_ring_wait((i32)500);
        while (_xt_ring_read(&ev[0]) >= (i32)0)
            {
            }
        waits = waits + (u32)1;
        }
    Stdio.printf(gLeft == (u32)0 ? "done\n" : "timeout\n");
    return 0;
    }
