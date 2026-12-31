// protorun.xc — the out-of-process plugin tests (#1860, plugin-abi.md §9):
// the same Spice and Fence protocols as proto.xc and protohost.xc, driven
// through a runner. Modes:
//   crash   crash the runner five times, restarting after each: the call in
//           flight fails interrupted, the next call runs a new runner, and
//           after five starts in a minute the next restart is invalidated
//   tamper  change the verified copy after load, before openIsolated: the
//           runner checks the copy again and refuses it
//   close   open isolated, call, close: the runner exits with the connection
//     protorun <bundle> <crash|tamper|close>
#import "Stdio.xc"
#import "Process.xc"
#import "Plugin.xc"
#import "IPC.xc"
#import "Files.xc"
#import "Thread.xc"

protocol Fence :version(2.1) :ipc
    {
    void emit(Data* bytes, block reply void(i32 used, Error* e));
    }

protocol Spice :version(1.2) :ipc
    {
    void render(SharedBuffer* src, u32 w, u32 h, block reply void(SharedBuffer* out, Error* e));
    void name(block reply void(String* n, Error* e));
    }

class HostFence <Fence>
    {
    void emit(Data* bytes, block reply void(i32 used, Error* e))
        {
        reply((i32)bytes.length() * (i32)2, nil);
        }
    }

bool answerYes(String* name, String* publisher, String* domain, String* keyId)
    {
    return true;
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

String* gName;
Error* gNameErr;
Error* gCrashErr;

i32 main(void)
    {
    String* b = Process.argument((u32)1);
    String* mode = Process.argument((u32)2);
    Plugin.provide(Fence.ipc(), (Object*)new HostFence());
    Plugin* p = Plugin.load(b, &answerYes);
    if (p == (Plugin*)0)
        {
        Stdio.printf("refused: %s\n", Plugin.lastError().cString());
        return (i32)1;
        }
    if (mode.equals(String.withCString("tamper")))
        {
        String* mf = String.withFormat("%s/bundle.json", p.directory().cString());
        Data* d = Files.readData(mf);
        if (d == (Data*)0)
            {
            Stdio.printf("no manifest\n");
            return (i32)1;
            }
        d.appendByte((u8)' ');
        Files.writeData(mf, d);
        Spice* s = (Spice* ?)p.openIsolated(Spice.ipc());
        gName = nil;
        gNameErr = nil;
        if (s != (Spice*)0)
            s.name(block void(String* n, Error* e) {
                gName = n;
                gNameErr = e;
                RunLoop.main().stop();
                });
        RunLoop.main().run();
        Stdio.printf("name %s (%s)\n", gName != nil ? gName.cString() : "nil", msg(gNameErr));
        return (i32)0;
        }
    if (mode.equals(String.withCString("close")))
        {
        Spice* s = (Spice* ?)p.openIsolated(Spice.ipc());
        gName = nil;
        gNameErr = nil;
        s.name(block void(String* n, Error* e) {
            gName = n;
            gNameErr = e;
            RunLoop.main().stop();
            });
        RunLoop.main().run();
        Stdio.printf("name %s (%s)\n", gName != nil ? gName.cString() : "nil", msg(gNameErr));
        IPC.connection((Object*)s).invalidate();
        Thread.sleepMs((u32)200);
        Stdio.printf("closed\n");
        Thread.sleepMs((u32)300);
        return (i32)0;
        }
    Spice* s = (Spice* ?)p.openIsolated(Spice.ipc());
    if (s == (Spice*)0)
        return (i32)1;
    SharedBuffer* src = SharedBuffer.withLength((u64)4);
    for (u32 round = (u32)0; round < (u32)5; round++)
        {
        gCrashErr = nil;
        s.render(src, (u32)0xDEAD, (u32)2, block void(SharedBuffer* out, Error* e) {
            gCrashErr = e;
            RunLoop.main().stop();
            });
        RunLoop.main().run();
        Stdio.printf("crash %u: %s\n", round, msg(gCrashErr));
        gName = nil;
        gNameErr = nil;
        s.name(block void(String* n, Error* e) {
            gName = n;
            gNameErr = e;
            RunLoop.main().stop();
            });
        RunLoop.main().run();
        Stdio.printf("round %u: %s (%s)\n", round, gName != nil ? gName.cString() : "nil", msg(gNameErr));
        }
    return (i32)0;
    }
