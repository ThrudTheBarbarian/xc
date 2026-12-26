// app.xc — a program that waits on the loader's ring in worker mode (as a
// run loop built on it does) with a WebSocket and a Url.fetch in flight: the
// socket's messages and its close, and the fetch's answer, must all reach it
// while it waits (#1956). The page owns the socket for a blocked worker, as
// it does the worker's fetches; before, the worker's own socket needed its
// event loop, which never ran while it waited. run.sh loads it from a server
// that echoes on /echo.
#use Stdio
#import "WebSocket.xc"

extern i32 _xt_ring_wait(i32 timeoutMs);
extern i32 _xt_ring_read(i32* ev8);

u32 gLeft = 0;

i32 main(void)
    {
    gLeft = 5;
    WebSocket* ws = WebSocket.connect(Url.withCString("echo"));
    ws.deliver(block void(WebSocketMessage* m) {
        if (m == (WebSocketMessage*)0)              // closed
            Stdio.printf("ws closed: %u\n", (u32)ws.closeCode());
        else if (m.isText())
            {
            Stdio.printf("ws text: %s\n", m.text().cString());
            if (m.text().equals(String.withCString("bye")))
                ws.close();
            }
        else
            Stdio.printf("ws binary: %u bytes\n", m.data().length());
        gLeft = gLeft - 1;
        });
    ws.sendText(String.withCString("hello"));
    u8 raw[3] = { 1, 2, 3 };
    ws.sendBytes(&raw[0], 3);
    ws.sendText(String.withCString("bye"));
    Url.withCString("hello.txt").fetch(block void(u32 status, String* body) {
        Stdio.printf("fetch: %u %u\n", status, body == (String*)0 ? (u32)0 : body.byteLength());
        gLeft = gLeft - 1;
        });
    i32 ev[8];
    u32 waits = 0;
    while (gLeft > (u32)0 && waits < (u32)20)
        {
        _xt_ring_wait((i32)500);
        while (_xt_ring_read(&ev[0]) >= (i32)0)
            {
            }
        waits = waits + (u32)1;
        }
    Stdio.printf(gLeft == (u32)0 ? "done\n" : "timeout\n");
    return 0;
    }
