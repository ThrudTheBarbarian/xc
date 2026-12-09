//xtc-na: xt6502, m68k, arm9, wasm32 — no descriptors to wait on there (FdWatch)
// runloop_fdwatch.xc — FdWatch (#1190): a run loop woken when a socket is
// ready.  A connected pair on 127.0.0.1: the peer's watch hears each write;
// a handler that leaves the data unread hears it again (level-triggered), but
// only after it has returned; a cancelled watch hears nothing more; a socket
// closed under its watch is reported once, as FD_ERROR, and the watch ends;
// a watch for FD_WRITABLE on an idle connection fires at once; one on a
// non-blocking connect to a closed port hears FD_ERROR (on Windows too, where
// WSAPoll would never report it).
#import "Foundation.xc"
#import "Socket.xc"
#import "FdWatch.xc"

Socket* gClient = (Socket*)0;
Socket* gPeer = (Socket*)0;
FdWatch* gWatch = (FdWatch*)0;
u32 gCalls = (u32)0;
bool gInside = false;
bool gOverlap = false;
u32 gPhase = (u32)0;

void sendText(u8* s)
    {
    u32 n = (u32)0;
    while (s[n] != (u8)0)
        n = n + (u32)1;
    gClient.write(s, n);
    }

String* drain(Socket* s)
    {
    u8 buf[64];
    i32 n = s.read(&buf[0], (u32)63);
    if (n < (i32)0)
        n = (i32)0;
    buf[n] = (u8)0;
    return String.withCString(&buf[0]);
    }

// Run the main loop until a block stops it, or 20 s pass (a bound for a
// loaded machine; each step stops the loop as soon as its event comes).
void runFor(u8* what)
    {
    Timer* guard = RunLoop.main().after((u32)20000, block void(void) {
        Stdio.printf("timed out\n");
        RunLoop.main().stop();
    });
    RunLoop.main().run();
    guard.cancel();
    }

i32 main(void)
    {
    try
        {
        Socket* server = Socket.listenLoopback((u16)0);
        gClient = Socket.connect(String.withCString("127.0.0.1"), server.localPort());
        gPeer = server.accept((i32)5000);
        }
    catch (SocketError e)
        {
        Stdio.printf("no loopback: %s\n", e.message().cString());
        return 1;
        }
    RunLoop* loop = RunLoop.main();

    // 1: each write wakes the loop; the first time the handler leaves the data
    // unread, so it is called again, but never while it is still running
    gWatch = FdWatch.watch(loop, gPeer.fd(), (u32)FD_READABLE, block void(u32 ready) {
        if (gInside)
            gOverlap = true;
        gInside = true;
        gCalls = gCalls + (u32)1;
        if (gCalls == (u32)1)
            {
            Time.delayJiffies((u32)3);   // slow, and the data left unread
            gInside = false;
            return;
            }
        Stdio.printf("call %d: readable %d, read \"%s\"\n", gCalls, (ready & (u32)FD_READABLE) != (u32)0 ? 1 : 0, drain(gPeer).cString());
        gInside = false;
        RunLoop.main().stop();
    });
    sendText("hello");
    runFor("first");
    Stdio.printf("calls %d, overlapped %d\n", gCalls, gOverlap ? 1 : 0);

    // 2: a cancelled watch hears nothing more
    gWatch.cancel();
    gCalls = (u32)0;
    sendText("ignored");
    loop.after((u32)150, block void(void) { RunLoop.main().stop(); });
    runFor("cancelled");
    Stdio.printf("after cancel: calls %d, cancelled %d\n", gCalls, gWatch.isCancelled() ? 1 : 0);
    drain(gPeer);

    // 3: writable at once
    FdWatch* wr = FdWatch.watch(loop, gClient.fd(), (u32)FD_WRITABLE, block void(u32 ready) {
        Stdio.printf("client writable %d\n", (ready & (u32)FD_WRITABLE) != (u32)0 ? 1 : 0);
        RunLoop.main().stop();
    });
    runFor("writable");
    wr.cancel();

    // 4: the peer closed under its watch: one FD_ERROR, and the watch ends
    gCalls = (u32)0;
    gWatch = FdWatch.watch(loop, gPeer.fd(), (u32)FD_READABLE, block void(u32 ready) {
        gCalls = gCalls + (u32)1;
        Stdio.printf("closed under the watch: error %d\n", (ready & (u32)FD_ERROR) != (u32)0 ? 1 : 0);
        // it is reported within about half a second (the poller looks again every 500 ms); a second
        // report would come within the next look, which the stop below still waits a little for
        RunLoop.main().after((u32)700, block void(void) { RunLoop.main().stop(); });
    });
    gPeer.close();
    runFor("closed");
    Stdio.printf("closed: calls %d, watch ended %d\n", gCalls, gWatch.isCancelled() ? 1 : 0);
    gClient.close();

    // 5: a non-blocking connect to a port nobody listens on fails with FD_ERROR
    u16 port = (u16)0;
    try
        {
        Socket* gone = Socket.listenLoopback((u16)0);
        port = gone.localPort();
        gone.close();
        }
    catch (SocketError e2)
        {
        return 1;
        }
    u8 addr[16];
    for (i32 i = (i32)0; i < (i32)16; i = i + (i32)1)
        addr[i] = (u8)0;
#if OS_darwin
    addr[0] = (u8)16;
    addr[1] = (u8)2;
#else
    addr[0] = (u8)2;
#endif
    addr[2] = (u8)((u32)port >> (u32)8);
    addr[3] = (u8)((u32)port & (u32)255);
    addr[4] = (u8)127;
    addr[7] = (u8)1;
#if OS_windows
    u64 s = socket((i32)2, (i32)1, (i32)6);
    u32 on = (u32)1;
    ioctlsocket(s, (i32)0x8004667E, &on);     // FIONBIO
    connect(s, &addr[0], (i32)16);
    i64 cfd = (i64)s;
#else
    i32 s = socket((i32)2, (i32)1, (i32)6);
    fcntl(s, (i32)4, (i32)_SOCKET_O_NONBLOCK);  // F_SETFL
    connect(s, &addr[0], (u32)16);
    i64 cfd = (i64)s;
#endif
    FdWatch* cw = FdWatch.watch(loop, cfd, (u32)FD_WRITABLE, block void(u32 ready) {
        Stdio.printf("refused connect: error %d\n", (ready & (u32)FD_ERROR) != (u32)0 ? 1 : 0);
        RunLoop.main().stop();
    });
    runFor("refused");
    cw.cancel();
#if OS_windows
    closesocket(s);
#else
    close(s);
#endif
    return 0;
    }
