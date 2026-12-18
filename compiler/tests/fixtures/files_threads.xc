//xtc-flags: target=arm64
//xtc-na: wasm32,xt6502,m68k — the workers are Threads
// Four threads write and read back files of their own at once. Files' handles
// come from one table in the runtime, shared by every thread: a handle is
// never given to two threads, and a close on one thread never takes away
// another's, so each thread reads back exactly what it wrote.
#use Stdio
#import "Files.xc"
#import "Thread.xc"

class Worker
    {
    i32 _n;
    i32 _bad;
    void init(void)
        {
        _n = 0;
        _bad = 0;
        }
    void run(void)
        {
        for (i32 i = 0; i < 300; i++)
            {
            String* p = String.withFormat("tmp/files_threads_%d.tmp", _n);
            String* t = String.withFormat("worker %d, pass %d\n", _n, i);
            if (!Files.writeText(p, t))
                _bad = _bad + 1;
            String* r = Files.readText(p);
            if (r == (String*)0 || !r.equals(t))
                _bad = _bad + 1;
            }
        }
    }

i32 main(void)
    {
    // Scratch files go in tmp/ (ignored by git).
    Files.createDirectory(String.withCString("tmp"));
    Array* ws = new Array();
    Array* ts = new Array();
    for (i32 k = 0; k < 4; k++)
        {
        Worker* w = new Worker();
        w._n = k;
        ws.add(w);
        ts.add(Thread.spawn(&w.run));
        }
    i32 bad = 0;
    for (u32 k = 0; k < (u32)4; k++)
        {
        ((Thread*)ts.get(k)).join();
        bad = bad + ((Worker*)ws.get(k))._bad;
        }
    Stdio.printf("files_threads: %d bad of 1200\n", bad);
    return 0;
    }
