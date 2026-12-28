//xtc-na: xt6502, m68k, arm9, wasm32, win64, ios — no Unix-domain sockets there
// unix_socket.xc — Unix-domain sockets: a listener at a path, a connection
// to it from this process, bytes both ways, the peer as the kernel saw it
// (this process and user), a pipe's read end sent with the bytes and read
// through the copy that arrived, and the failures: nothing listening, a
// path already taken, a path too long, too many descriptors.
#import "Foundation.xc"
#import "Socket.xc"

i32 pipe(i32* fds);
i32 read(i32 fd, u8* buf, i32 len);
i32 write(i32 fd, u8* buf, i32 len);
i32 close(i32 fd);
i32 getpid(void);
u32 geteuid(void);
i32 unlink(u8* path);

String* readSome(Socket* s)
    {
    u8 buf[64];
    if (!s.waitReadable((i32)2000))
        return String.withCString("(nothing)");
    i32 n = s.read(&buf[0], (u32)63);
    if (n < (i32)0)
        return String.withCString("(closed)");
    buf[n] = (u8)0;
    return String.withCString(&buf[0]);
    }

void sayPeer(u8* who, Socket* s)
    {
    SocketPeer* p = s.peer();
    if (p == (SocketPeer*)0)
        {
        Stdio.printf("%s: no peer\n", who);
        return;
        }
    Stdio.printf("%s: peer is this process %d, this user %d\n", who,
                 (i32)(p.pid() == getpid() ? 1 : 0), (i32)(p.uid() == geteuid() ? 1 : 0));
    }

// A second listener on a path already taken.
void listenAgain(String* path)
    {
    try
        {
        Socket* again = Socket.listenUnix(path);
        Stdio.printf("listened twice?\n");
        again.close();
        }
    catch (SocketError e)
        {
        Stdio.printf("path taken: %d\n", (i32)(e.message().hasPrefix(String.withCString("cannot listen on ")) ? 1 : 0));
        }
    }

i32 main(void)
    {
    String* path = String.withFormat("/tmp/xc-unix-socket-%d.sock", getpid());
    unlink(path.cString());
    try
        {
        Socket* l = Socket.listenUnix(path);
        Socket* c = Socket.connectUnix(path);
        Socket* a = l.accept((i32)2000);
        if (a == (Socket*)0)
            {
            Stdio.printf("no connection\n");
            return 1;
            }
        c.writeString(String.withCString("ping"));
        Stdio.printf("server got: %s\n", readSome(a).cString());
        a.writeString(String.withCString("pong"));
        Stdio.printf("client got: %s\n", readSome(c).cString());
        sayPeer("server", a);
        sayPeer("client", c);

        // A pipe's read end goes along with one byte.
        i32 pf[2];
        pipe(&pf[0]);
        u8* msg = "through the pipe";
        write(pf[1], msg, (i32)16);
        close(pf[1]);
        u8 one = (u8)'x';
        Stdio.printf("sent with a descriptor: %d\n", (i32)(c.writeWithFds(&one, (u32)1, &pf[0], (u32)1) ? 1 : 0));
        close(pf[0]);
        a.waitReadable((i32)2000);
        u8 b[4];
        i32 got[4];
        u32 nf = (u32)0;
        i32 n = a.readWithFds(&b[0], (u32)4, &got[0], (u32)4, &nf);
        Stdio.printf("received %d byte(s) and %d descriptor(s)\n", n, (i32)nf);
        if (nf == (u32)1)
            {
            u8 text[32];
            i32 k = read(got[0], &text[0], (i32)31);
            text[k < (i32)0 ? 0 : k] = (u8)0;
            Stdio.printf("read through it: %s\n", &text[0]);
            close(got[0]);
            }

        i32 many[65];
        for (i32 i = 0; i < 65; i++)
            many[i] = (i32)0;
        Stdio.printf("65 descriptors: %d\n", (i32)(c.writeWithFds(&one, (u32)1, &many[0], (u32)65) ? 1 : 0));

        listenAgain(path);
        c.close();
        a.close();
        l.close();
        }
    catch (SocketError e)
        {
        Stdio.printf("failed: %s\n", e.message().cString());
        }
    unlink(path.cString());

    try
        {
        Socket* s = Socket.connectUnix(path);
        Stdio.printf("connected to nothing?\n");
        s.close();
        }
    catch (SocketError e)
        {
        Stdio.printf("nothing listening: %d\n", (i32)(e.message().hasPrefix(String.withCString("cannot connect to the socket ")) ? 1 : 0));
        }
    try
        {
        String* longPath = String.withCString("/tmp/");
        for (i32 i = 0; i < 120; i++)
            longPath.appendCString("x");
        Socket* s = Socket.connectUnix(longPath);
        s.close();
        }
    catch (SocketError e)
        {
        Stdio.printf("too long: %d\n", (i32)(e.message().hasPrefix(String.withCString("a Unix socket path is 1 to ")) ? 1 : 0));
        }
    return 0;
    }
