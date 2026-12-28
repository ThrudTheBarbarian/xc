#!/bin/bash
# unix-socket.sh — Unix-domain sockets between two processes: the server's
# Socket.peer() names the client's process and user, a descriptor the client
# sends (an open file) is read through on the server's side, and on Linux
# the peer's pidfd is the client's process: it becomes readable when the
# client exits. On Linux a readCredited with three descriptors beside the
# byte gives who wrote them as well. The host only (Linux or macOS).
set -u
XC_PLAT=${XC_PLAT:-$( [ "$(uname -s)" = Darwin ] && echo osx || echo linux )}
cd "$(dirname "$0")/../.." || exit 1
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
host=arm64; [ "$XC_PLAT" = linux ] && { host=x86_64; [ "$(uname -m)" = aarch64 ] && host=arm64; }

cat > "$W/server.xc" <<'XC'
#import "Foundation.xc"
#import "Socket.xc"
#import "Process.xc"
i32 read(i32 fd, u8* buf, i32 len);
i32 close(i32 fd);
u32 geteuid(void);
struct _PollFd { i32 fd; i16 events; i16 revents; }
#if OS_macos
i32 poll(pointer fds, u32 n, i32 timeout);
#else
i32 poll(pointer fds, u64 n, i32 timeout);
#endif
i32 main(void)
{
    try
        {
        Socket* l = Socket.listenUnix(Process.argument((u32)1));
        Stdio.printf("listening\n");
        Socket* a = l.accept((i32)20000);
        if (a == (Socket*)0)
            {
            Stdio.printf("no client\n");
            return 1;
            }
        SocketPeer* p = a.peer();
        Stdio.printf("peer pid %d same user %d\n", p.pid(), (i32)(p.uid() == geteuid() ? 1 : 0));
        a.waitReadable((i32)10000);
        u8 b[8];
        i32 fds[4];
        u32 nf = (u32)0;
        i32 n = a.readWithFds(&b[0], (u32)8, &fds[0], (u32)4, &nf);
        Stdio.printf("got %d byte(s), %d descriptor(s)\n", n, (i32)nf);
        if (nf == (u32)1)
            {
            u8 t[64];
            i32 k = read(fds[0], &t[0], (i32)63);
            t[k < (i32)0 ? 0 : k] = (u8)0;
            Stdio.printf("file says: %s", &t[0]);
            close(fds[0]);
            }
#if OS_linux
        // After passCredentials, readCredited brings the kernel's record of
        // who wrote the bytes beside the descriptors that came with them.
        a.passCredentials();
        a.writeString(String.withCString("go"));
        a.waitReadable((i32)10000);
        u8 mb[8];
        i32 mn = a.readCredited(&mb[0], (u32)8);
        i32 mf[4];
        u32 mcount = a.takeFds(&mf[0], (u32)4);
        SocketPeer* w = a.sender();
        Stdio.printf("credited: %d byte(s), %d descriptor(s), %s, same user %d\n", mn, (i32)mcount,
                      w != nil && w.pid() == p.pid() ? "from the client" : "from elsewhere",
                      (i32)(w != nil && w.uid() == geteuid() ? 1 : 0));
        for (u32 i = (u32)0; i < mcount; i++)
            close(mf[i]);
#endif
        a.writeString(String.withCString("bye"));
#if OS_macos
        Stdio.printf("pidfd: %d\n", p.pidfd());
#else
        if (p.pidfd() < (i32)0)
            Stdio.printf("pidfd: none\n");
        else
            {
            _PollFd q;
            q.fd = p.pidfd();
            q.events = (i16)1;
            q.revents = (i16)0;
            i32 r = poll((pointer)&q, (u64)1, (i32)10000);
            Stdio.printf("pidfd: the client's exit seen %d\n", (i32)(r > (i32)0 ? 1 : 0));
            }
#endif
        }
    catch (SocketError e)
        {
        Stdio.printf("server failed: %s\n", e.message().cString());
        return 1;
        }
    return 0;
}
XC

cat > "$W/client.xc" <<'XC'
#import "Foundation.xc"
#import "Socket.xc"
#import "Process.xc"
i32 open(u8* path, i32 flags, ...);
i32 close(i32 fd);
i32 getpid(void);
i32 main(void)
{
    try
        {
        Socket* c = Socket.connectUnix(Process.argument((u32)1));
        Stdio.printf("client pid %d\n", getpid());
        i32 f = open(Process.argument((u32)2).cString(), (i32)0);
        u8 one = (u8)'x';
        c.writeWithFds(&one, (u32)1, &f, (u32)1);
        close(f);
#if OS_linux
        c.waitReadable((i32)10000);
        u8 g[8];
        c.read(&g[0], (u32)7);                  // the server's "go"
        i32 gf[3];
        for (i32 i = 0; i < 3; i++)
            gf[i] = open(Process.argument((u32)2).cString(), (i32)0);
        u8 two = (u8)'y';
        c.writeWithFds(&two, (u32)1, &gf[0], (u32)3);
        for (i32 i = 0; i < 3; i++)
            close(gf[i]);
#endif
        c.waitReadable((i32)10000);
        u8 b[8];
        i32 n = c.read(&b[0], (u32)7);
        b[n < (i32)0 ? 0 : n] = (u8)0;
        Stdio.printf("client heard: %s\n", &b[0]);
        }
    catch (SocketError e)
        {
        Stdio.printf("client failed: %s\n", e.message().cString());
        return 1;
        }
    return 0;
}
XC

fail=0
printf 'a line from a file the client opened\n' > "$W/file.txt"
for c in bin/$XC_PLAT/xcc bin/$XC_PLAT/xcc-xc; do
    [ -x "$c" ] || continue
    n=$(basename "$c")
    for O in 0 2; do
        for p in server client; do
            "$c" -q -O$O -A $host -H . -o "$W/$p" "$W/$p.xc" > "$W/e" 2>&1 || { echo "FAIL $n O$O: $p does not build: $(head -c 300 "$W/e")"; fail=1; continue 2; }
        done
        sock="$W/s.sock"; rm -f "$sock"
        "$W/server" "$sock" > "$W/so" 2>&1 & sp=$!
        for i in $(seq 1 100); do grep -q listening "$W/so" 2>/dev/null && break; sleep 0.05; done
        "$W/client" "$sock" "$W/file.txt" > "$W/co" 2>&1; crc=$?
        wait $sp; src=$?
        cpid=$(sed -n 's/^client pid //p' "$W/co")
        if [ "$XC_PLAT" = linux ]; then
            pidline="pidfd: the client's exit seen 1"
            # a readCredited brings the writer's credentials and pidfd with the
            # three descriptors sent beside the byte
            credited="credited: 1 byte(s), 3 descriptor(s), from the client, same user 1
"
        else
            pidline="pidfd: -1"
            credited=""
        fi
        want="listening
peer pid $cpid same user 1
got 1 byte(s), 1 descriptor(s)
file says: a line from a file the client opened
${credited}$pidline"
        if [ $crc = 0 ] && [ $src = 0 ] && [ -n "$cpid" ] && [ "$(cat "$W/so")" = "$want" ] && grep -qx "client heard: bye" "$W/co"; then
            echo "PASS $n $host-O$O"
        else
            echo "FAIL $n $host-O$O (client $crc, server $src)"; sed 's/^/    server: /' "$W/so"; sed 's/^/    client: /' "$W/co"; fail=1
        fi
    done
done
exit $fail
