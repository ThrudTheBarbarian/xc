//xtc-na: xt6502, m68k, arm9, wasm32 — no UDP sockets on this platform
// udp_socket.xc — UdpSocket (#2108): UDP datagrams on loopback, IPv4 and
// IPv6.  A NAT hole-punch pattern: two sockets bound to free loopback ports
// each send to the other's address before either has received anything (on
// the internet, that is what opens both NATs), then each receives the other's
// datagram with its address and port and replies through sendTo(peer).  Also
// an empty datagram (length 0, not "none"), a name resolved (localhost), the
// TTL, IPv6 loopback, multicast join/send/receive/leave on loopback, delivery
// on the run loop through FdWatch, and a closed socket.
#import "Foundation.xc"
#import "UdpSocket.xc"
#import "FdWatch.xc"

i32 gFails;
bool gLoopGot;
String* gLoopText;

void ck(bool ok, u8* what)
    {
    if (!ok)
        gFails = gFails + (i32)1;
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    }

// The IPv6 loopback interface's name (or index) per host.
u8* loopIface(void)
    {
#if OS_windows
    return (u8*)"1";
#elif OS_macos || OS_ios
    return (u8*)"lo0";
#else
    return (u8*)"lo";
#endif
    }

i32 main(void)
    {
    try
        {
        // ── NAT hole punching on loopback ─────────────────────────────────────
        UdpSocket* a = UdpSocket.bindLoopback((u16)0);
        UdpSocket* b = UdpSocket.bindLoopback((u16)0);
        u16 pa = a.localPort();
        u16 pb = b.localPort();
        ck(pa != (u16)0 && pb != (u16)0 && pa != pb, (u8*)"bind: two loopback sockets get free ports");
        String* local = String.withCString("127.0.0.1");
        // both send before either receives
        bool sa = a.sendString(String.withCString("ping-a"), local, pb);
        bool sb = b.sendString(String.withCString("ping-b"), local, pa);
        ck(sa && sb, (u8*)"hole punch: both send before either receives");
        UdpPeer* fromB = new UdpPeer();
        UdpPeer* fromA = new UdpPeer();
        u8 buf[128];
        i32 na = a.receiveWithin((i32)2000, &buf[0], (u32)128, fromB);
        bool gotA = na == (i32)6 && buf[0] == (u8)'p' && buf[4] == (u8)'-' && buf[5] == (u8)'b'
                    && fromB.host().equals(String.withCString("127.0.0.1")) && fromB.port() == pb && !fromB.isIPv6();
        i32 nb = b.receiveWithin((i32)2000, &buf[0], (u32)128, fromA);
        bool gotB = nb == (i32)6 && buf[0] == (u8)'p' && buf[4] == (u8)'-' && buf[5] == (u8)'a'
                    && fromA.host().equals(String.withCString("127.0.0.1")) && fromA.port() == pa && !fromA.isIPv6();
        ck(gotA && gotB, (u8*)"hole punch: each receives the other's datagram with its address and port");
        // reply through the peer the datagram came from
        bool r1 = a.sendTo(fromB, (u8*)"pong-a", (u32)6);
        i32 nr = b.receiveWithin((i32)2000, &buf[0], (u32)128, fromA);
        bool rep = nr == (i32)6 && buf[4] == (u8)'-' && buf[5] == (u8)'a' && fromA.port() == pa;
        r1 = b.sendTo(fromA, (u8*)"pong-b", (u32)6) && r1;
        nr = a.receiveWithin((i32)2000, &buf[0], (u32)128, fromB);
        rep = rep && nr == (i32)6 && buf[4] == (u8)'-' && buf[5] == (u8)'b' && fromB.port() == pb && r1;
        ck(rep, (u8*)"sendTo replies to the peer address");
        // Data in and out
        Data* d = Data.withBytes((u8*)"block", (u32)5);
        bool sd = b.sendData(d, local, pa);
        Data* rd = a.receiveData((u32)128, fromB, (i32)2000);
        ck(sd && rd != (Data*)0 && rd.length() == (u32)5 && rd.byteAt((u32)0) == (u8)'b' && fromB.port() == pb,
           (u8*)"sendData and receiveData");
        // an empty datagram is a datagram, not "none"
        bool se = b.send((u8*)0, (u32)0, local, pa);
        i32 ne = a.receiveWithin((i32)2000, &buf[0], (u32)128, fromB);
        ck(se && ne == (i32)0 && fromB.port() == pb, (u8*)"an empty datagram has length 0");
        // nothing waiting
        ck(a.receive(&buf[0], (u32)128, fromB) == (i32)-1 && !a.waitReadable((i32)0) && !a.waitReadable((i32)20),
           (u8*)"nothing waiting: receive -1, waitReadable false");
        // a name resolves
        bool sn = a.sendString(String.withCString("named"), String.withCString("localhost"), pb);
        i32 nn = b.receiveWithin((i32)2000, &buf[0], (u32)128, fromA);
        ck(sn && nn == (i32)5 && buf[0] == (u8)'n' && fromA.port() == pa, (u8*)"a host name resolves (localhost)");
        // TTL
        bool ttl = a.setTtl((i32)4) && !a.setTtl((i32)0) && !a.setTtl((i32)300);
        bool st = a.sendString(String.withCString("ttl"), local, pb);
        i32 nt = b.receiveWithin((i32)2000, &buf[0], (u32)128, fromA);
        ck(ttl && st && nt == (i32)3, (u8*)"setTtl: 1..255, datagrams still arrive");

        // ── IPv6 loopback ─────────────────────────────────────────────────────
        UdpSocket* a6 = UdpSocket.bindV6Loopback((u16)0);
        UdpSocket* b6 = UdpSocket.bindV6Loopback((u16)0);
        u16 qa = a6.localPort();
        u16 qb = b6.localPort();
        bool s6 = a6.sendString(String.withCString("six"), String.withCString("::1"), qb);
        UdpPeer* from6 = new UdpPeer();
        i32 n6 = b6.receiveWithin((i32)2000, &buf[0], (u32)128, from6);
        bool v6ok = qa != (u16)0 && qb != (u16)0 && qa != qb && s6 && n6 == (i32)3 && buf[0] == (u8)'s'
                    && from6.host().equals(String.withCString("::1")) && from6.isIPv6() && from6.port() == qa;
        bool r6 = b6.sendTo(from6, (u8*)"six!", (u32)4);
        i32 n6r = a6.receiveWithin((i32)2000, &buf[0], (u32)128, from6);
        v6ok = v6ok && r6 && n6r == (i32)4 && from6.port() == qb && from6.host().equals(String.withCString("::1"));
        ck(v6ok, (u8*)"IPv6 loopback: bind, send, ::1 sender, sendTo reply");
        ck(a6.setTtl((i32)8) && b6.setTtl((i32)8), (u8*)"IPv6 setTtl");
        bool se6 = a6.send((u8*)0, (u32)0, String.withCString("::1"), qb);
        i32 ne6 = b6.receiveWithin((i32)2000, &buf[0], (u32)128, from6);
        ck(se6 && ne6 == (i32)0, (u8*)"IPv6 empty datagram");

        // ── multicast on loopback ─────────────────────────────────────────────
        UdpSocket* m = UdpSocket.open(false);
        m.setReuse(true);
        m.bindTo(String.withCString("0.0.0.0"), (u16)0);
        String* grp = String.withCString("239.255.0.1");
        bool j1 = m.joinGroupOn(grp, local);
        bool mi = m.setMulticastInterface(local);
        bool ml = m.setMulticastLoopback(true);
        bool ms = m.sendString(String.withCString("mc"), grp, m.localPort());
        i32 nm = m.receiveWithin((i32)2000, &buf[0], (u32)128, from6);
        bool l1 = m.leaveGroupOn(grp, local);
        bool mok = j1 && mi && ml && ms && nm == (i32)2 && buf[0] == (u8)'m' && l1;
        ck(mok, (u8*)"multicast IPv4: join on loopback, send, receive, leave");
        bool jd = m.joinGroup(grp);
        bool ld = m.leaveGroup(grp);
        ck(jd && ld, (u8*)"multicast IPv4: join and leave the default interface");
        UdpSocket* m6 = UdpSocket.open(true);
        m6.setReuse(true);
        m6.bindTo(String.withCString("::"), (u16)0);
        String* grp6 = String.withCString("ff02::1");
        String* lo6 = String.withCString(loopIface());
        // Linux's loopback has no multicast route for IPv6 and Wine's stack
        // refuses the join, so the options and join/leave are checked here
        // (a join that succeeds must leave cleanly); delivery is checked for
        // IPv4.
        bool j6 = m6.joinGroupOn(grp6, lo6);
        bool mi6 = m6.setMulticastInterface(lo6);
        bool ml6 = m6.setMulticastLoopback(true);
        bool t6 = m6.setTtl((i32)1);
        bool l6 = m6.leaveGroupOn(grp6, lo6);
        bool m6ok = mi6 && ml6 && t6 && l6 == j6;
        ck(m6ok, (u8*)"multicast IPv6: interface, TTL, loopback, join and leave agree");
        m.close();
        m6.close();

        // ── on the run loop through FdWatch ───────────────────────────────────
        UdpSocket* la = UdpSocket.bindLoopback((u16)0);
        UdpSocket* lb = UdpSocket.bindLoopback((u16)0);
        FdWatch* w = FdWatch.watch(RunLoop.main(), lb.fd(), (u32)FD_READABLE, block void(u32 ready) {
            u8 lbuf[64];
            UdpPeer* lf = new UdpPeer();
            i32 ln = lb.receive(&lbuf[0], (u32)64, lf);
            if (ln > (i32)0 && (ready & (u32)FD_READABLE) != (u32)0)
                {
                lbuf[ln] = (u8)0;
                gLoopText = String.withCString(&lbuf[0]);
                gLoopGot = true;
                }
            RunLoop.main().stop();
        });
        la.sendString(String.withCString("loop"), local, lb.localPort());
        Timer* guard = RunLoop.main().after((u32)4000, block void(void) { RunLoop.main().stop(); });
        RunLoop.main().run();
        guard.cancel();
        w.cancel();
        ck(gLoopGot && gLoopText.equals(String.withCString("loop")), (u8*)"FdWatch on the run loop delivers a datagram");

        // ── closed socket ─────────────────────────────────────────────────────
        la.close();
        ck(!la.isOpen() && la.fd() < (i64)0 && la.localPort() == (u16)0
           && !la.sendString(String.withCString("x"), local, lb.localPort())
           && la.receiveWithin((i32)0, &buf[0], (u32)128, fromA) == (i32)-1
           && !la.waitReadable((i32)0),
           (u8*)"a closed socket refuses everything");
        }
    catch (UdpSocketError e)
        {
        Stdio.printf("  FAIL error: %s\n", e.message().cString());
        gFails = gFails + (i32)1;
        }
    Stdio.printf("%s: udp_socket (%d failed)\n", gFails == (i32)0 ? (u8*)"PASS" : (u8*)"FAIL", gFails);
    return gFails == (i32)0 ? (i32)0 : (i32)1;
    }
