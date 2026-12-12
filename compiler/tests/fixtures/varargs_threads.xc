// varargs_threads.xc — variadic calls from several threads at once (#1317).
// On the targets that packed variadic arguments into one global buffer, a
// second thread's call overwrote the first's arguments before they were read:
// a string formatted on thread 7 came out with thread 2's numbers. Each call
// now packs into its own frame. Eight threads format the same pattern 20000
// times each and count the strings that are not what they asked for.
//xtc-na: xt6502,m68k — no threads there (importing Thread.xc is an error)
#import "Stdio.xc"
#import "Foundation.xc"
#import "Thread.xc"

class Worker
    {
    i32 _id;
    i32 _bad;
    void run(void)
        {
        for (i32 i = (i32)0; i < (i32)20000; i = i + (i32)1)
            {
            String* s = String.withFormat("%d %d %d %d %d", _id, _id * (i32)10, _id * (i32)100, _id * (i32)1000, i);
            String* t = String.withFormat("%d %d %d %d %d", _id, _id * (i32)10, _id * (i32)100, _id * (i32)1000, i);
            if (!s.equals(t))
                _bad = _bad + (i32)1;
            }
        }
    }

i32 main(void)
    {
    // The workers outlive their threads: a ^ does not retain its receiver.
    Array* ws = new Array();
    Array* ts = new Array();
    for (i32 k = (i32)1; k <= (i32)8; k = k + (i32)1)
        {
        Worker* w = new Worker();
        w._id = k;
        ws.add((Object*)w);
        ts.add((Object*)Thread.spawn(&w.run));
        }
    for (u32 k = (u32)0; k < ts.count(); k = k + (u32)1)
        ((Thread*)ts.get(k)).join();
    i32 bad = (i32)0;
    for (u32 k = (u32)0; k < ws.count(); k = k + (u32)1)
        bad = bad + ((Worker*)ws.get(k))._bad;
    Stdio.printf("threads 8, mismatches %d\n", bad);
    return 0;
    }
