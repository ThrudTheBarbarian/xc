// client.xc — tests/ipc/macos.sh's client, one case per run:
//
//     client install <name> <worker> [old]   client uninstall <name>
//     client calls <name>                    client cdhash <name> <hex>
//     client crash <name>                    client major <name>
//     client older <name>                    client raw <name>
#import "Foundation.xc"
#import "IPC.xc"
#import "XPC.xc"
#import "calc.xc"

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

i32 main(void)
    {
    String* mode = Process.argument((u32)1);
    String* name = Process.argument((u32)2);
    if (mode.equals(String.withCString("install")))
        {
        IPCAgent* a = IPCAgent.make(name, Process.argument((u32)3));
        a.arguments.add((Object*)name);
        if (Process.argumentCount() > (u32)4)
            a.arguments.add((Object*)Process.argument((u32)4));
        try
            {
            IPC.install(a);
            Stdio.printf("installed\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install: %s\n", msg((Error*)e));
            return (i32)1;
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("uninstall")))
        {
        try
            {
            IPC.uninstall(name);
            Stdio.printf("uninstalled\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("uninstall: %s\n", msg((Error*)e));
            return (i32)1;
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("calls")))
        {
        // the default requirement: this client is signed ad hoc, so it is
        // the worker's code directory hash that IPC.install recorded
        auto c = Calc.connect(name, nil);
        auto r1 = c.addWait((i32)2, (i32)40, (u32)0);
        Stdio.printf("add %ld (%s)\n", r1.sum, msg(r1.error));
        auto r2 = c.echoWait(String.withCString("hello"), (u32)0);
        Stdio.printf("echo %s (%s)\n", r2.back == nil ? "-" : r2.back.cString(), msg(r2.error));
        auto r3 = c.echoWait(String.withCString(""), (u32)0);
        Stdio.printf("echo error: %s\n", msg(r3.error));
        Calc* cc = c;
        cc.note(String.withCString("a"));
        cc.note(String.withCString("b"));
        auto r4 = c.notesWait((u32)0);
        Stdio.printf("notes %ld\n", r4.n);
        cc.add((i32)20, (i32)22, block void(i32 sum, Error* e) {
            Stdio.printf("async add %ld (%s)\n", sum, msg(e));
            RunLoop.main().stop();
        });
        RunLoop.main().run();
        Stdio.printf("peer %ld.%ld\n", c.peerVersionMajor(), c.peerVersionMinor());
        return (i32)0;
        }
    if (mode.equals(String.withCString("cdhash")))
        {
        auto c = Calc.connect(name, IPCRequirement.cdhash(Process.argument((u32)3)));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("cdhash: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("crash")))
        {
        auto c = Calc.connect(name, nil);
        auto p1 = c.pidWait((u32)0);
        auto r1 = c.crashWait((u32)0);
        Stdio.printf("crash: %s\n", msg(r1.error));
        // launchd starts the worker again for the next message
        auto r2 = c.addWait((i32)3, (i32)4, (u32)0);
        auto p2 = c.pidWait((u32)0);
        Stdio.printf("after: add %ld (%s), new process %s\n", r2.sum, msg(r2.error), p1.pid != p2.pid ? "yes" : "no");
        return (i32)0;
        }
    if (mode.equals(String.withCString("major")))
        {
        IPCInterface* i = Calc.ipc();
        i.major = (u32)2;
        Calc* c = (Calc*)IPC.connect(name, i, nil);
        auto r = ((_XtIPC_Calc_Proxy*)c).addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("major: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("older")))
        {
        // this client is newer than the "old" worker
        auto c = Calc.connect(name, nil);
        auto r1 = c.notesWait((u32)0);
        auto r2 = c.echoWait(String.withCString("x"), (u32)0);
        auto r3 = c.addWait((i32)5, (i32)6, (u32)0);
        Stdio.printf("older: %s\nolder: %s\nolder: add %ld; peer %ld.%ld\n", msg(r1.error), msg(r2.error), r3.sum,
                     c.peerVersionMajor(), c.peerVersionMinor());
        return (i32)0;
        }
    if (mode.equals(String.withCString("raw")))
        {
        // a message that is not an IPC message, straight through XPC
        pointer x = xpc_connection_create_mach_service(name.cString(), (pointer)0, (u64)0);
        xpc_connection_set_event_handler(x, block void(pointer e) { });
        xpc_connection_resume(x);
        pointer m = xpc_dictionary_create((u8**)0, (pointer)0, (u64)0);
        xpc_dictionary_set_data(m, "x", (pointer)"garbage", (u64)7);
        pointer r = xpc_connection_send_message_with_reply_sync(x, m);
        u64 n = (u64)0;
        u8* b = (u8*)xpc_dictionary_get_data(r, "x", &n);
        IPCError* why = nil;
        IPCMessage* im = IPCMessage.decode(b, n, &why);
        if (im != nil && im.kind == IPCMessage.error())
            Stdio.printf("raw: %s\n", msg((Error*)_ipc_errorFrom(im.payload)));
        else
            Stdio.printf("raw: no error reply\n");
        // and the worker still answers properly framed calls
        auto c = Calc.connect(name, nil);
        auto r2 = c.addWait((i32)8, (i32)9, (u32)0);
        Stdio.printf("raw: then add %ld (%s)\n", r2.sum, msg(r2.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("none")))
        {
        auto c = Calc.connect(name, nil);
        auto r = c.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("none: %s\n", msg(r.error));
        auto c2 = Calc.connect(name, IPCRequirement.none());
        auto r2 = c2.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("none: %s\n", msg(r2.error));
        return (i32)0;
        }
    Stdio.printf("client: no mode '%s'\n", mode.cString());
    return (i32)2;
    }
