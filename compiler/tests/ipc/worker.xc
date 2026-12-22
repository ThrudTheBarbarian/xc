// worker.xc — the worker tests/ipc/macos.sh installs as a launchd job.
//
//     worker <name> [old]
//
// launchd starts it with the first message for <name>. With "old" it serves
// Calc as an earlier 1.1 would have: only `add`, and an `echo` whose
// signature was different.
#import "Foundation.xc"
#import "IPC.xc"
#import "calc.xc"

i32 getpid(void);

i32 gNotes;

class CalcImpl <Calc>
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e)) { reply(a + b, nil); }
    void echo(String* s, block reply void(String* back, Error* e))
        {
        if (s.byteLength() == (u32)0)
            {
            reply(nil, (Error*)IPCError.withC(IPCError.remote(), "nothing to echo"));
            return;
            }
        String* b = String.withString(s);
#if SWAPPED
        b.appendCString("?");               // other code, for macos.sh's M7
#else
        b.appendCString("!");
#endif
        reply(b, nil);
        }
    void note(String* s) { gNotes = gNotes + (i32)1; }
    void notes(block reply void(i32 n, Error* e)) { reply(gNotes, nil); }
    void crash(block reply void(bool ok, Error* e)) { Process.exit((i32)3); }
    void pid(block reply void(i32 pid, Error* e)) { reply(getpid(), nil); }
    }

i32 main(void)
    {
    String* name = Process.argument((u32)1);
    IPCInterface* i = Calc.ipc();
    if (Process.argument((u32)2).equals(String.withCString("old")))
        {
        i.minor = (u32)1;
        i.hashes.set((u32)1, (Object*)String.withCString("0000000000000000"));
        while (i.hashes.count() > (u32)2)
            {
            i.hashes.removeAt((u32)2);
            i.methods.removeAt((u32)2);
            }
        }
    IPC.serve(name, i, (Object*)new CalcImpl(), nil);
    RunLoop.main().run();
    return (i32)0;
    }
