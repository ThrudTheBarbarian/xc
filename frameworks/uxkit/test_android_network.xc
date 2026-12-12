// test_android_network.xc — NetworkMonitor on Android, through UXKit's driver (ConnectivityManager),
// in an app as an app runs (UXApplication.run): started, the first path follows at once; each change
// of the default network is posted on the main loop.  run_android_network.sh turns Wi-Fi and mobile
// data off and Wi-Fi back on while it runs and reads the paths from the log.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXAndroidDriver.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXGeometry.xc"
#import "NetworkMonitor.xc"

extern void ux_and_test_watchdog(i32 ms, i32 rc);

class Controller : Object<UXApplicationDelegate>
    {
    weak : UXApplication* app;
    UXWindow* win;
    i32 heard;
    i32 applicationDidStart(UXApplication* a)
        {
        app = a;
        win = new UXWindow();
        a.addWindow(win);
        win.open((u8*)"network", UXGeom.make((i16)0, (i16)0, (i16)320, (i16)240), new UXView());
        win.displayAll();
        NotificationCenter.shared().addObserver((Object*)self, &self.changed, String.withCString((u8*)NETWORK_PATH_DID_CHANGE), (Object*)0);
        NetworkMonitor.start();
        Stdio.printf("STARTED\n");
        Controller* me = self;
        RunLoop.main().after((u32)36000, block void(void) { me.finish(); });
        ux_and_test_watchdog((i32)60000, (i32)2); // a wedge fails, never hangs
        return (i32)0;
        }
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        NetworkPath* p = (NetworkPath* ?)n.userInfo.get((Hashable*)String.withCString((u8*)"path"));
        Stdio.printf("PATH %d: satisfied %d expensive %d constrained %d interfaces %u\n", heard, p.satisfied ? 1 : 0,
                     p.expensive ? 1 : 0, p.constrained ? 1 : 0, p.interfaces);
        }
    void finish(void)
        {
        NetworkMonitor.stop();
        Stdio.printf("DONE: %d path(s), running %d\n", heard, NetworkMonitor.isRunning() ? 1 : 0);
        app.stop();
        }
    }

void main(void)
    {
    UXApplication* app = new UXApplication();
    gDriver = new UXAndroidDriver();
    app.setDelegate(new Controller());
    app.run(); // hands the thread to the shell
    }
