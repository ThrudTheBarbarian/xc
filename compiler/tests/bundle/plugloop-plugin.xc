// plugloop-plugin.xc — a plugin that posts to its host's NotificationCenter,
// RunLoop.main() and OperationQueue.main(), which it shares with the host
// through libRuntime (tests/bundle/plugin-loop.sh, #1853).
#import "Stdio.xc"
#import "NotificationCenter.xc"
#import "RunLoop.xc"
#import "OperationQueue.xc"
class Loop
    {
    static void notify(void) { NotificationCenter.shared().post(String.withCString("ping"), (Object*)0); }
    static void onLoop(void) { RunLoop.main().post(block void(void) { Stdio.printf("loop: from the plugin\n"); }); }
    static void onQueue(void) { OperationQueue.main().addBlock(block void(void) { Stdio.printf("queue: from the plugin\n"); }); }
    static Object* center(void) { return NotificationCenter.shared(); }
    static Object* loop(void) { return RunLoop.main(); }
    static Object* queue(void) { return OperationQueue.main(); }
    }
