// plugloop-host.xc — loads a plugin that posts a notification and schedules
// work on RunLoop.main() and OperationQueue.main(), and checks that its own
// center sees the notification and its own loop runs the work: the host and
// the plugin share one copy of each (tests/bundle/plugin-loop.sh, #1853).
#import "Stdio.xc"
#import "Process.xc"
#import "Plugin.xc"
#import "NotificationCenter.xc"
#import "RunLoop.xc"
#import "OperationQueue.xc"
typedef void Do_t(void);
typedef Object* Get_t(void);
bool yes(String* name, String* publisher, String* domain, String* keyId) { return true; }
u32 gNotes = (u32)0;
class Watcher
    {
    void ping(Notification* n) { gNotes = gNotes + (u32)1; }
    }
i32 main(void)
{
    Plugin* p = Plugin.load(Process.argument((u32)1), &yes);
    if (p == (Plugin*)0) { Stdio.printf("refused: %s\n", Plugin.lastError().cString()); return 1; }
    Do_t* notify = (Do_t*)p.symbol(String.withCString("Loop$notify"));
    Do_t* onLoop = (Do_t*)p.symbol(String.withCString("Loop$onLoop"));
    Do_t* onQueue = (Do_t*)p.symbol(String.withCString("Loop$onQueue"));
    Get_t* center = (Get_t*)p.symbol(String.withCString("Loop$center"));
    Get_t* loop = (Get_t*)p.symbol(String.withCString("Loop$loop"));
    Get_t* queue = (Get_t*)p.symbol(String.withCString("Loop$queue"));
    Stdio.printf("one center %d, loop %d, queue %d\n", center() == (Object*)NotificationCenter.shared() ? 1 : 0,
                 loop() == (Object*)RunLoop.main() ? 1 : 0, queue() == (Object*)OperationQueue.main() ? 1 : 0);
    Watcher* w = new Watcher();
    NotificationCenter.shared().addObserver((Object*)w, &w.ping, String.withCString("ping"), (Object*)0);
    notify();
    Stdio.printf("notified %u\n", gNotes);
    onLoop();
    onQueue();
    RunLoop.main().post(block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    return 0;
}
