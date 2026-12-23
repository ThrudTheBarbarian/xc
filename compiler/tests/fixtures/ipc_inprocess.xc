//xtc-na: xt6502, m68k, wasm32, arm9 — the in-process transport needs threads and a monotonic clock (RunLoop)
// ipc_inprocess.xc — an :ipc protocol through the in-process transport
// (private:docs/Design/ipc.md): the generated proxy, records and dispatcher,
// asynchronous and blocking calls, every reply exactly once.
//
//   I1  blocking calls: scalars, a String, a SecureCodable class, an enum
//   I2  the implementation's own error reaches the caller
//   I3  a reply block the implementation drops reports noReply
//   I4  a blocking call that is never answered times out
//   I5  an asynchronous call's reply runs on the main run loop
//   I6  a call with no reply block
//   I7  nothing serving the name; a major version the worker does not have
//   I8  a method an older worker lacks fails with unsupportedMethod; one
//       whose signature changed without a major bump, signatureMismatch
//   I9  IPC.status: a service this process serves is running; an unknown
//       name is notInstalled
//   I10 limits, each failing the call with tooLarge and leaving the
//       connection usable: a call larger than the client's limit is not
//       sent; a reply larger than the client's limit; a call larger than the
//       worker's; a reply larger than the worker's is not sent; a reply
//       nested deeper than the client's limit
#import "Foundation.xc"
#import "IPC.xc"

enum Mood = {calm, cross};

class Point <SecureCodable>
    {
    i32 x;
    i32 y;
    void encodeWithCoder(Coder* c) { c.encodeI32(x, "x"); c.encodeI32(y, "y"); }
    void initWithCoder(Coder* c) { x = c.decodeI32("x"); y = c.decodeI32("y"); }
    }

protocol Calc :version(1.2) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    void echo(String* s, block reply void(String* back, Error* e));
    void shift(Point* p, i32 by, Mood m, block reply void(Point* moved, Mood mood, Error* e));
    void drop(i32 x, block reply void(i32 y, Error* e));
    void hang(block reply void(bool done, Error* e));
    void note(String* s);
    }

protocol Calc2 :version(2.0) :ipc
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e));
    }

i32 gNotes;
block gHeld void(bool done, Error* e);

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
        b.appendCString("!");
        reply(b, nil);
        }
    void shift(Point* p, i32 by, Mood m, block reply void(Point* moved, Mood mood, Error* e))
        {
        Point* q = new Point();
        q.x = p.x + by;
        q.y = p.y + by;
        reply(q, m == calm ? cross : calm, nil);
        }
    void drop(i32 x, block reply void(i32 y, Error* e)) { }
    void hang(block reply void(bool done, Error* e)) { gHeld = reply; }
    void note(String* s) { gNotes = gNotes + (i32)1; }
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

// Echoes ten times over, for I10.
class LongImpl : CalcImpl
    {
    void echo(String* s, block reply void(String* back, Error* e))
        {
        String* b = new String();
        for (u32 i = (u32)0; i < (u32)10; i++)
            b.append(s);
        reply(b, nil);
        }
    }

string big(Error* e)
    {
    if (e == nil)
        return "none";
    IPCError* ie = (IPCError* ?)(Object*)e;
    if (ie == nil || ie.code() != IPCError.tooLarge())
        return "not tooLarge";
    return e.message().cString();
    }

i32 main(void)
    {
    Calc.serve(String.withCString("org.example.calc"), new CalcImpl(), nil);
    auto cp = Calc.connect(String.withCString("org.example.calc"), nil);
    Calc* c = cp;

    // I1
    auto r1 = cp.addWait((i32)2, (i32)40, (u32)0);
    Stdio.printf("I1 add %ld (%s)\n", r1.sum, msg(r1.error));
    auto r2 = cp.echoWait(String.withCString("hello"), (u32)0);
    Stdio.printf("I1 echo %s\n", r2.back.cString());
    Point* p = new Point();
    p.x = (i32)1;
    p.y = (i32)2;
    auto r3 = cp.shiftWait(p, (i32)10, calm, (u32)0);
    Stdio.printf("I1 shift %ld,%ld mood %ld\n", r3.moved.x, r3.moved.y, (i32)r3.mood);
    // I2
    auto r4 = cp.echoWait(String.withCString(""), (u32)0);
    Stdio.printf("I2 %s\n", msg(r4.error));
    // I3
    auto r5 = cp.dropWait((i32)1, (u32)0);
    Stdio.printf("I3 %s\n", msg(r5.error));
    // I4
    auto r6 = cp.hangWait((u32)50);
    Stdio.printf("I4 %s\n", msg(r6.error));
    // I6
    c.note(String.withCString("x"));
    c.note(String.withCString("y"));
    // I5
    c.add((i32)20, (i32)22, block void(i32 sum, Error* e) {
        Stdio.printf("I5 add %ld (%s), notes %ld\n", sum, msg(e), gNotes);
        RunLoop.main().stop();
    });
    RunLoop.main().run();
    // I7
    // the general form, through IPC itself
    Calc* none = (Calc*)IPC.connect(String.withCString("org.example.none"), Calc.ipc(), nil);
    auto r7 = ((_XtIPC_Calc_Proxy*)none).addWait((i32)1, (i32)1, (u32)0);
    Stdio.printf("I7 %s\n", msg(r7.error));
    auto two = Calc2.connect(String.withCString("org.example.calc"), nil);
    auto r8 = two.addWait((i32)1, (i32)1, (u32)0);
    Stdio.printf("I7 %s\n", msg(r8.error));
    // I8: a worker built with Calc 1.1, which had only `add`, and whose
    // `echo` took something else
    IPCInterface* old = Calc.ipc();
    old.minor = (u32)1;
    old.hashes.set((u32)1, (Object*)String.withCString("0000000000000000"));
    while (old.hashes.count() > (u32)2)
        {
        old.hashes.removeAt((u32)2);
        old.methods.removeAt((u32)2);
        }
    IPC.serve(String.withCString("org.example.old"), old, (Object*)new CalcImpl(), nil);
    auto o = Calc.connect(String.withCString("org.example.old"), nil);
    auto r9 = o.shiftWait(p, (i32)1, calm, (u32)0);
    auto r10 = o.echoWait(String.withCString("x"), (u32)0);
    Calc_addReply* r11 = o.addWait((i32)3, (i32)4, (u32)0);
    Stdio.printf("I8 %s\nI8 %s\nI8 add %ld; peer %ld.%ld\n", msg(r9.error), msg(r10.error), r11.sum,
                 o.peerVersionMajor(), o.peerVersionMinor());
    // I9
    Stdio.printf("I9 %s, %s\n", IPCStatus.name(IPC.status(String.withCString("org.example.calc"))).cString(),
                 IPCStatus.name(IPC.status(String.withCString("org.example.none"))).cString());
    // I10
    String* lname = String.withCString("org.example.long");
    Calc.serve(lname, new LongImpl(), nil);
    auto lp = Calc.connect(lname, nil);
    String* hundred = new String();
    for (u32 i = (u32)0; i < (u32)100; i++)
        hundred.appendByte((u8)'a' + (u8)(i % (u32)26));
    CoderLimits* cl = IPC.connection(lp).limits();
    CoderLimits* wl = IPC.limits(lname);
    cl.maxBytes = (u32)50;
    Stdio.printf("I10 %s\n", big(lp.echoWait(hundred, (u32)0).error));
    cl.maxBytes = (u32)600;
    Stdio.printf("I10 %s\n", big(lp.echoWait(hundred, (u32)0).error));
    cl.maxBytes = (u32)16777216;
    wl.maxBytes = (u32)50;
    Stdio.printf("I10 %s\n", big(lp.echoWait(hundred, (u32)0).error));
    wl.maxBytes = (u32)600;
    Stdio.printf("I10 %s\n", big(lp.echoWait(hundred, (u32)0).error));
    wl.maxBytes = (u32)16777216;
    cl.maxDepth = (u32)1;
    Stdio.printf("I10 %s\n", big(lp.shiftWait(p, (i32)1, calm, (u32)0).error));
    cl.maxDepth = (u32)64;
    Stdio.printf("I10 then echo %u bytes (%s)\n", lp.echoWait(hundred, (u32)0).back.byteLength(),
                 msg(lp.echoWait(hundred, (u32)0).error));
    return (i32)0;
    }
