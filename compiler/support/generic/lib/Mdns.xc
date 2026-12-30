// Mdns.xc — service discovery on one subnet, as much of multicast DNS
// (RFC 6762, DNS-SD RFC 6763) as the par worker daemon needs: a daemon
// advertises `_xcd._tcp.local` — its port, and a TXT `pool=` so projects on
// one LAN keep separate host sets — and a program browses for it.
//
// The group is 224.0.0.251, port 5353. A browser sends one query from a port
// of its own with the unicast-response bit set, and every daemon answers it
// directly (a "legacy unicast" response, which the standard asks for when the
// query did not come from 5353); the daemon's address is the datagram's
// source, so no A record is needed, and no host name. The daemon answers
// queries for the service only; the system's own responder (Bonjour, Avahi)
// keeps its port with us through SO_REUSEPORT/SO_REUSEADDR and is not
// consulted. One subnet only: multicast does not cross routers or VPNs, by
// the owner's decision.
//
// The query also goes to the group on the loopback, where the daemon has
// joined it too, so a program finds the daemons of its own machine when it
// may not use the local network: macOS's Local Network privacy refuses a
// process without that permission every multicast datagram on the network
// (sendto fails with EHOSTUNREACH, and none arrives), on the loopback none.
// A daemon that answers on both is taken once, at its network address.
#import "UdpSocket.xc"
#import "ParDevice.xc"   // the clock

#define MDNS_PORT 5353
#define MDNS_SERVICE "_xcd._tcp.local"

// A service found by a browse: where it is, and its pool.
class MdnsService : Object
    {
    String* host;       // dotted IPv4, the datagram's source
    u16 port;           // from the SRV record
    String* pool;       // from TXT pool=, "" when none
    }

class Mdns
    {
    // ── DNS wire helpers ───────────────────────────────────────────────
    static void put16(Data* d, u32 v)
        {
        d.appendByte((u8)(v >> 8));
        d.appendByte((u8)(v & 255));
        }
    static void put32(Data* d, u32 v)
        {
        Mdns.put16(d, v >> 16);
        Mdns.put16(d, v & 65535);
        }
    // A name as labels: "a.b.c" -> 1 a 1 b 1 c 0.
    static void putName(Data* d, u8* name)
        {
        u32 at = (u32)0;
        while (name[at] != (u8)0)
            {
            u32 end = at;
            while (name[end] != (u8)0 && name[end] != (u8)'.')
                end = end + (u32)1;
            d.appendByte((u8)(end - at));
            for (u32 i = at; i < end; i = i + (u32)1)
                d.appendByte(name[i]);
            at = name[end] == (u8)'.' ? end + (u32)1 : end;
            }
        d.appendByte((u8)0);
        }
    static u32 rd16(u8* p, u32 at)
        {
        return ((u32)p[at] << 8) | (u32)p[at + (u32)1];
        }
    // The name at *at, as "a.b.c" (compression pointers followed); *at
    // moves past the name's bytes in the packet. Null when malformed.
    static String* readName(u8* p, u32 n, u32* at)
        {
        String* s = new String();
        u32 pos = *at;
        bool jumped = false;
        u32 hops = (u32)0;
        while (pos < n)
            {
            u32 len = (u32)p[pos];
            if (len == (u32)0)
                {
                if (!jumped)
                    *at = pos + (u32)1;
                return s;
                }
            if ((len & (u32)0xC0) == (u32)0xC0)
                {
                if (pos + (u32)1 >= n || hops > (u32)16)
                    return (String*)0;
                u32 to = ((len & (u32)0x3F) << 8) | (u32)p[pos + (u32)1];
                if (!jumped)
                    *at = pos + (u32)2;
                jumped = true;
                hops = hops + (u32)1;
                pos = to;
                continue;
                }
            if (pos + (u32)1 + len > n)
                return (String*)0;
            if (s.byteLength() > (u32)0)
                s.appendByte((u8)'.');
            for (u32 i = (u32)0; i < len; i = i + (u32)1)
                s.appendByte(p[pos + (u32)1 + i]);
            pos = pos + (u32)1 + len;
            }
        return (String*)0;
        }
    static bool sameName(String* a, u8* b)
        {
        u32 i = (u32)0;
        while (i < a.byteLength() && b[i] != (u8)0)
            {
            u8 x = a.byteAt(i);
            u8 y = b[i];
            if (x >= (u8)'A' && x <= (u8)'Z') x = x + (u8)32;
            if (y >= (u8)'A' && y <= (u8)'Z') y = y + (u8)32;
            if (x != y)
                return false;
            i = i + (u32)1;
            }
        return i == a.byteLength() && b[i] == (u8)0;
        }

    // ── The packets ────────────────────────────────────────────────────
    // A query for the service's instances (PTR), asking for a unicast reply.
    static Data* query(void)
        {
        Data* d = new Data();
        Mdns.put16(d, (u32)0);          // id
        Mdns.put16(d, (u32)0);          // flags: a standard query
        Mdns.put16(d, (u32)1);          // one question
        Mdns.put16(d, (u32)0);
        Mdns.put16(d, (u32)0);
        Mdns.put16(d, (u32)0);
        Mdns.putName(d, MDNS_SERVICE);
        Mdns.put16(d, (u32)12);         // PTR
        Mdns.put16(d, (u32)0x8001);     // IN, unicast response wanted
        return d;
        }
    // Whether a packet is a query that asks for the service.
    static bool asksForService(u8* p, u32 n)
        {
        if (n < (u32)12 || ((u32)p[2] & (u32)0x80) != (u32)0)
            return false;
        u32 qd = Mdns.rd16(p, (u32)4);
        u32 at = (u32)12;
        for (u32 q = (u32)0; q < qd; q = q + (u32)1)
            {
            String* name = Mdns.readName(p, n, &at);
            if (name == (String*)0 || at + (u32)4 > n)
                return false;
            u32 type = Mdns.rd16(p, at);
            at = at + (u32)4;
            if (Mdns.sameName(name, MDNS_SERVICE) && (type == (u32)12 || type == (u32)255))
                return true;
            }
        return false;
        }
    // A daemon's answer: the service's instance (PTR), where it is (SRV)
    // and its pool and version (TXT).
    static Data* answer(u8* instance, u16 port, u8* pool, u8* version)
        {
        String* inst = String.withCString(instance);
        inst.appendCString(".");
        inst.appendCString(MDNS_SERVICE);
        Data* d = new Data();
        Mdns.put16(d, (u32)0);
        Mdns.put16(d, (u32)0x8400);     // a response, authoritative
        Mdns.put16(d, (u32)0);
        Mdns.put16(d, (u32)3);          // three answers
        Mdns.put16(d, (u32)0);
        Mdns.put16(d, (u32)0);
        // PTR _xcd._tcp.local -> <instance>._xcd._tcp.local
        Mdns.putName(d, MDNS_SERVICE);
        Mdns.put16(d, (u32)12);
        Mdns.put16(d, (u32)1);
        Mdns.put32(d, (u32)120);
        Data* rd = new Data();
        Mdns.putName(rd, inst.cString());
        Mdns.put16(d, rd.length());
        d.appendBytes(rd.bytes(), rd.length());
        // SRV <instance> -> port, target xcd.local (unused: the address is the datagram's source)
        Mdns.putName(d, inst.cString());
        Mdns.put16(d, (u32)33);
        Mdns.put16(d, (u32)0x8001);     // IN, cache-flush
        Mdns.put32(d, (u32)120);
        rd = new Data();
        Mdns.put16(rd, (u32)0);         // priority
        Mdns.put16(rd, (u32)0);         // weight
        Mdns.put16(rd, (u32)port);
        Mdns.putName(rd, "xcd.local");
        Mdns.put16(d, rd.length());
        d.appendBytes(rd.bytes(), rd.length());
        // TXT <instance> -> "pool=<pool>" "ver=<version>"
        Mdns.putName(d, inst.cString());
        Mdns.put16(d, (u32)16);
        Mdns.put16(d, (u32)0x8001);
        Mdns.put32(d, (u32)120);
        rd = new Data();
        String* t1 = String.withCString("pool=");
        t1.appendCString(pool);
        rd.appendByte((u8)t1.byteLength());
        rd.appendBytes(t1.cString(), t1.byteLength());
        String* t2 = String.withCString("ver=");
        t2.appendCString(version);
        rd.appendByte((u8)t2.byteLength());
        rd.appendBytes(t2.cString(), t2.byteLength());
        Mdns.put16(d, rd.length());
        d.appendBytes(rd.bytes(), rd.length());
        return d;
        }
    // A response's SRV port and TXT pool for the service, or null when the
    // packet is not one (the address is the sender's).
    static MdnsService* parseAnswer(u8* p, u32 n, String* host, u8* version)
        {
        if (n < (u32)12 || ((u32)p[2] & (u32)0x80) == (u32)0)
            return (MdnsService*)0;
        u32 qd = Mdns.rd16(p, (u32)4);
        u32 an = Mdns.rd16(p, (u32)6) + Mdns.rd16(p, (u32)8) + Mdns.rd16(p, (u32)10);
        u32 at = (u32)12;
        for (u32 q = (u32)0; q < qd; q = q + (u32)1)
            {
            if (Mdns.readName(p, n, &at) == (String*)0)
                return (MdnsService*)0;
            at = at + (u32)4;
            }
        bool ours = false;
        u16 port = (u16)0;
        String* pool = new String();
        bool sameVersion = false;
        for (u32 a = (u32)0; a < an && at < n; a = a + (u32)1)
            {
            String* name = Mdns.readName(p, n, &at);
            if (name == (String*)0 || at + (u32)10 > n)
                break;
            u32 type = Mdns.rd16(p, at);
            u32 rdlen = Mdns.rd16(p, at + (u32)8);
            at = at + (u32)10;
            if (at + rdlen > n)
                break;
            if (type == (u32)12 && Mdns.sameName(name, MDNS_SERVICE))
                ours = true;
            else if (type == (u32)33 && rdlen >= (u32)6)
                port = (u16)Mdns.rd16(p, at + (u32)4);
            else if (type == (u32)16)
                {
                u32 q = at;
                while (q < at + rdlen)
                    {
                    u32 len = (u32)p[q];
                    q = q + (u32)1;
                    if (q + len > at + rdlen)
                        break;
                    if (len >= (u32)5 && p[q] == (u8)'p' && p[q + (u32)1] == (u8)'o' && p[q + (u32)2] == (u8)'o' && p[q + (u32)3] == (u8)'l' && p[q + (u32)4] == (u8)'=')
                        {
                        pool = new String();
                        for (u32 i = (u32)5; i < len; i = i + (u32)1)
                            pool.appendByte(p[q + i]);
                        }
                    if (len >= (u32)4 && p[q] == (u8)'v' && p[q + (u32)1] == (u8)'e' && p[q + (u32)2] == (u8)'r' && p[q + (u32)3] == (u8)'=')
                        {
                        String* v = new String();
                        for (u32 i = (u32)4; i < len; i = i + (u32)1)
                            v.appendByte(p[q + i]);
                        sameVersion = v.equals(String.withCString(version));
                        }
                    q = q + len;
                    }
                }
            at = at + rdlen;
            }
        if (!ours || port == (u16)0 || !sameVersion)
            return (MdnsService*)0;
        MdnsService* s = new MdnsService();
        s.host = host;
        s.port = port;
        s.pool = pool;
        return s;
        }

    // ── Browsing ───────────────────────────────────────────────────────
    // The daemons on this subnet that answer, of the given pool ("" for
    // those with none) and this xcc version: MdnsService each. A browse
    // listens for `first` ms at least. Past that it stops once no daemon has
    // answered for `quiet` ms; while none has answered at all it listens on,
    // and it never listens longer than `most` ms. A fixed window missed the
    // daemon of a loaded machine, whose answer came late (#421). Only the
    // answers of daemons it takes count: another pool's daemon answering
    // says nothing about when this pool's will.
    static Array* browse(u8* pool, u8* version, i32 first, i32 quiet, i32 most)
        {
        Array* found = new Array();
        UdpSocket* s = (UdpSocket*)0;
        try
            {
            s = UdpSocket.bind((u16)0);
            }
        catch (UdpSocketError e)
            {
            return found;
            }
        String* group = String.withCString("224.0.0.251");
        Data* q = Mdns.query();
        bool sent = s.send(q.bytes(), q.length(), group, (u16)MDNS_PORT);
        if (!sent && ParDevice.reporting())
            Log.info("par: mdns: the query could not be sent on the local network (on macOS: is Local Network Access allowed?)");
        s.setMulticastInterface(String.withCString("127.0.0.1"));
        if (!s.send(q.bytes(), q.length(), group, (u16)MDNS_PORT) && ParDevice.reporting())
            Log.info("par: mdns: the query could not be sent on the loopback");
        i64 start = ParDevice.nowUs() / (i64)1000;
        i64 last = (i64)-1;          // when the latest daemon's answer came
        u8 buf[1500];
        UdpPeer* from = new UdpPeer();
        while (true)
            {
            i64 until = start + (i64)most;
            if (last >= (i64)0)
                {
                i64 settled = last + (i64)quiet;
                if (settled < start + (i64)first)
                    settled = start + (i64)first;
                if (settled < until)
                    until = settled;
                }
            i64 left = until - ParDevice.nowUs() / (i64)1000;
            if (left <= (i64)0)
                break;
            i32 n = s.receiveWithin((i32)left, &buf[0], (u32)1500, from);
            if (n <= (i32)0)
                continue;
            MdnsService* svc = Mdns.parseAnswer(&buf[0], (u32)n, from.host(), version);
            if (ParDevice.reporting())
                {
                Log.info("par: mdns: %d bytes from %s:%u after %ld ms, %s", n, from.host().cString(), (u32)from.port(),
                         ParDevice.nowUs() / (i64)1000 - start, svc == (MdnsService*)0 ? "not a daemon's answer" : "a daemon");
                }
            if (svc == (MdnsService*)0 || !svc.pool.equals(String.withCString(pool)))
                continue;
            last = ParDevice.nowUs() / (i64)1000;
            bool seen = false;
            for (u32 i = (u32)0; i < found.count(); i = i + (u32)1)
                {
                MdnsService* o = (MdnsService*)found.get(i);
                if (o.host.equals(svc.host) && o.port == svc.port)
                    seen = true;
                }
            if (!seen)
                found.add((Object*)svc);
            }
        s.close();
        if (ParDevice.reporting())
            Log.info("par: mdns: listened %ld ms", ParDevice.nowUs() / (i64)1000 - start);
        // A daemon of this machine that answered on the network as well as
        // on the loopback is taken at its network address.
        u32 k = (u32)0;
        while (k < found.count())
            {
            MdnsService* o = (MdnsService*)found.get(k);
            bool twice = false;
            if (o.host.equals(String.withCString("127.0.0.1")))
                {
                for (u32 i = (u32)0; i < found.count(); i = i + (u32)1)
                    {
                    MdnsService* p = (MdnsService*)found.get(i);
                    if (i != k && p.port == o.port && !p.host.equals(o.host))
                        twice = true;
                    }
                }
            if (twice)
                found.removeAt(k);
            else
                k = k + (u32)1;
            }
        return found;
        }
    }

// The daemon's responder: answers every query for the service with where
// this daemon is, and announces itself once when it starts. Runs on a
// thread of its own (Thread.spawn(&r.run)).
class MdnsResponder : Object
    {
    u16 _port;
    String* _pool;
    String* _version;
    bool _stop;

    void init(u16 port, String* pool, String* version)
        {
        _port = port;
        _pool = pool;
        _version = version;
        _stop = false;
        }
    void stop(void)
        {
        _stop = true;
        }
    void run(void)
        {
        UdpSocket* s = (UdpSocket*)0;
        try
            {
            s = UdpSocket.open(false);
            s.setReuse(true);
            s.bindTo(String.withCString("0.0.0.0"), (u16)MDNS_PORT);
            }
        catch (UdpSocketError e)
            {
            Log.info("xcd: mdns: cannot open port 5353, not advertising");
            return;
            }
        String* group = String.withCString("224.0.0.251");
        // The group on the default interface, then on the loopback (a system
        // with no multicast there refuses the second: no matter).
        s.joinGroup(group);
        s.joinGroupOn(group, String.withCString("127.0.0.1"));
        Data* a = Mdns.answer("xcd", _port, _pool.cString(), _version.cString());
        // The announcement fails when this process may not use the local
        // network (macOS's Local Network privacy): no program elsewhere can
        // find the daemon then, and those on this machine find it on the
        // loopback.
        if (!s.send(a.bytes(), a.length(), group, (u16)MDNS_PORT))
            Log.info("xcd: mdns: cannot send on the local network (on macOS: is Local Network access allowed?); found on this machine only");
        u8 buf[1500];
        UdpPeer* from = new UdpPeer();
        while (!_stop)
            {
            i32 n = s.receiveWithin((i32)500, &buf[0], (u32)1500, from);
            if (n <= (i32)0)
                continue;
            if (Mdns.asksForService(&buf[0], (u32)n))
                {
                if (ParDevice.reporting())
                    Log.info("xcd: mdns: query from %s:%u, answered", from.host().cString(), (u32)from.port());
                s.sendTo(from, a.bytes(), a.length());
                }
            }
        s.close();
        }
    }
