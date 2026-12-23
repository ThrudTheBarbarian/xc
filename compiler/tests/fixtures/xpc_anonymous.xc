//xtc-na: x86_64, win64, wasm32, arm9, m68k, xt6502, arm64-linux, ios — XPC is macOS's (iOS has no listeners)
// xpc_anonymous.xc — XPC through the declarations generated from the SDK's
// header (XPC.xc, by c2xc --header). An anonymous listener in this process,
// a connection to it through its endpoint, and messages both ways: a reply
// waited for, a reply delivered to a handler, and the peer's own messages.
// The handlers are ordinary xc blocks.
#import "Foundation.xc"
#import "Dispatch.xc"
#import "XPC.xc"

i32 main(void)
    {
    pointer q = dispatch_queue_create("org.example.xpc", (pointer)0);
    pointer listener = xpc_connection_create((u8*)0, q);
    xpc_connection_set_event_handler(listener, block void(pointer peer) {
        if (xpc_get_type(peer) != XPC_TYPE_CONNECTION)
            return;
        xpc_connection_set_event_handler(peer, block void(pointer msg) {
            if (xpc_get_type(msg) != XPC_TYPE_DICTIONARY)
                return;
            i64 a = xpc_dictionary_get_int64(msg, "a");
            u8* who = xpc_dictionary_get_string(msg, "who");
            pointer r = xpc_dictionary_create_reply(msg);
            xpc_dictionary_set_int64(r, "sum", a + (i64)1);
            xpc_dictionary_set_string(r, "hello", who);
            xpc_connection_send_message(peer, r);
            xpc_release(r);
        });
        xpc_connection_activate(peer);
    });
    xpc_connection_activate(listener);

    pointer ep = xpc_endpoint_create(listener);
    pointer c = xpc_connection_create_from_endpoint(ep);
    xpc_connection_set_event_handler(c, block void(pointer e) { });
    xpc_connection_activate(c);

    // A reply waited for.
    pointer m = xpc_dictionary_create((pointer)0, (pointer)0, (u64)0);
    xpc_dictionary_set_int64(m, "a", (i64)41);
    xpc_dictionary_set_string(m, "who", "sync");
    pointer r = xpc_connection_send_message_with_reply_sync(c, m);
    if (xpc_get_type(r) == XPC_TYPE_DICTIONARY)
        Stdio.printf("sum %lld, hello %s\n", xpc_dictionary_get_int64(r, "sum"),
                     xpc_dictionary_get_string(r, "hello"));
    xpc_release(r);
    xpc_release(m);

    // A reply delivered to a handler on another queue.
    pointer sem = dispatch_semaphore_create((i64)0);
    pointer rq = dispatch_queue_create("org.example.reply", (pointer)0);
    pointer m2 = xpc_dictionary_create((pointer)0, (pointer)0, (u64)0);
    xpc_dictionary_set_int64(m2, "a", (i64)99);
    xpc_dictionary_set_string(m2, "who", "async");
    xpc_connection_send_message_with_reply(c, m2, rq, block void(pointer rr) {
        if (xpc_get_type(rr) == XPC_TYPE_DICTIONARY)
            Stdio.printf("sum %lld, hello %s\n", xpc_dictionary_get_int64(rr, "sum"),
                         xpc_dictionary_get_string(rr, "hello"));
        dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, (u64)DISPATCH_TIME_FOREVER);
    xpc_release(m2);

    // The connection cancelled: its handler sees the error.
    pointer done = dispatch_semaphore_create((i64)0);
    pointer c2 = xpc_connection_create_from_endpoint(ep);
    xpc_connection_set_event_handler(c2, block void(pointer e) {
        if (e == XPC_ERROR_CONNECTION_INVALID)
            {
            Stdio.printf("cancelled\n");
            dispatch_semaphore_signal(done);
            }
    });
    xpc_connection_activate(c2);
    xpc_connection_cancel(c2);
    dispatch_semaphore_wait(done, (u64)DISPATCH_TIME_FOREVER);
    return (i32)0;
    }
