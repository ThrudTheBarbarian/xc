// plugux-host.xc — a UXKit app (#use <UXKit>) that loads a plugin which posts
// a notification and schedules work on RunLoop.main() and
// OperationQueue.main(): the app's UI loop runs the work and its observer sees
// the notification, libUXKit, the app and the plugin sharing libRuntime's
// copies (tests/bundle/plugin-uxloop.sh, #1908). The plugin's bundle is
// $PLUGIN.
#use <UXKit>
#import "Stdio.xc"
#import "Plugin.xc"
#import "OperationQueue.xc"
typedef void Do_t(void);
typedef Object* Get_t(void);
bool yes(String* name, String* publisher, String* domain, String* keyId) { return true; }
UXApplication* gHostApp;
u32 gNotes = (u32)0;
class Watcher
    {
    void ping(Notification* n) { gNotes = gNotes + (u32)1; }
    }
class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        win.open((u8*)"Plugin", UXGeom.make((i16)80, (i16)80, (i16)200, (i16)120), new UXView());
        app.addWindow(win);
        Plugin* p = Plugin.load(Platform.env(String.withCString("PLUGIN")), &yes);
        if (p == (Plugin*)0)
            {
            Stdio.printf("refused: %s\n", Plugin.lastError().cString());
            app.stop();
            return (i32)0;
            }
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
        // The UI loop runs what the plugin posted, then this.
        RunLoop.main().after((u32)300, block void(void) { gHostApp.stop(); });
        return (i32)0;
        }
    }
void main(void)
    {
    gDriver = new UXAppKitDriver();
    gHostApp = new UXApplication();
    gHostApp.setDelegate(new Delegate());
    gHostApp.run();
    }
