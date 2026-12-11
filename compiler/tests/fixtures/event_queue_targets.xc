// event_queue_targets.xc — EventQueue.make() is what EventQueue.xc documents on
// each target (#996): a queue where the system has something to wait on
// (kqueue, epoll, Windows sockets), and 0 where it has none (wasm32, and arm9,
// whose XTOS gives a program no poll(), pipe() or sockets yet), so a caller
// keeps its timed wait. Either way a short wait returns, and the program says
// whether make() matched the documented answer.
//xtc-na: m68k,xt6502 — no sockets, so EventQueue is not imported there
#import "Stdio.xc"
#import "EventQueue.xc"

i32 main(void)
    {
#if ARCH_armv7 || ARCH_wasm32
    bool expectQueue = false;
#else
    bool expectQueue = true;
#endif
    EventQueue* q = EventQueue.make();
    bool have = q != nil;
    if (have)
        q.wait((i32)1);   // nothing watched, nothing woken: times out
    Stdio.printf("event queue %s\n", have == expectQueue ? "as documented" : "NOT as documented");
    return 0;
    }
