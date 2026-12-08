//xtc-na: xt6502, m68k, arm9, wasm32 — no TCP sockets there (listenLoopback throws)
// socket_listen_loopback.xc — Socket.listenLoopback (#1132): a listener on
// 127.0.0.1 only, on a port the system picks (port 0), localPort() saying
// which. The process connects to itself on that port, and a line goes there
// and back. A connection's own localPort is its end, not the listener's; a
// closed socket's is 0.
#import "Foundation.xc"
#import "Socket.xc"

String* readLine(Socket* s)
    {
    u8 buf[64];
    u32 n = (u32)0;
    u8 c[1];
    while (n < (u32)63 && s.readExact(&c[0], (u32)1, (i32)5000) && c[0] != (u8)10)
        {
        buf[n] = c[0];
        n = n + (u32)1;
        }
    buf[n] = (u8)0;
    return String.withCString(&buf[0]);
    }

i32 main(void)
    {
    try
        {
        Socket* server = Socket.listenLoopback((u16)0);
        u16 port = server.localPort();
        Stdio.printf("listening: port given %d\n", (i32)(port != (u16)0 ? 1 : 0));
        Socket* client = Socket.connect(String.withCString("127.0.0.1"), port);
        Socket* peer = server.accept((i32)5000);
        if (peer == 0)
            {
            Stdio.printf("no connection\n");
            return (i32)1;
            }
        Stdio.printf("ends: client's own %d, peer's is the listener's %d\n",
                     (i32)(client.localPort() != port && client.localPort() != (u16)0 ? 1 : 0),
                     (i32)(peer.localPort() == port ? 1 : 0));
        client.writeString(String.withCString("GET /callback?code=xyz\n"));
        String* got = readLine(peer);
        Stdio.printf("server read: %s\n", got.cString());
        peer.writeString(String.withFormat("ok %lu\n", (u64)got.byteLength()));
        Stdio.printf("client read: %s\n", readLine(client).cString());
        peer.close();
        client.close();
        server.close();
        Stdio.printf("closed: port %d\n", (i32)server.localPort());
        }
    catch (SocketError e)
        {
        Stdio.printf("refused: %s\n", e.message().cString());
        }
    return (i32)0;
    }
