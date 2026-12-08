// UXBackgroundRefresh.xc — work the system lets the app do now and then while it is in the background:
// a mail client fetching new mail every so often, so the inbox is current when the user opens it, and
// so a notification can say what came.  The system decides when, from the interval asked for, the
// battery, the network and how the user uses the app; the work should be short and say when it is done.
//
// macOS: NSBackgroundActivityScheduler.  iOS: BGTaskScheduler; the app's Info.plist must name the
// identifier under BGTaskSchedulerPermittedIdentifiers and list "fetch" under UIBackgroundModes, and
// start() must be called while the app launches.  Elsewhere start() returns 0 for now.
#import "UXViewDriver.xc"

class UXBackgroundRefresh : Object
    {
    String* ident;
    i32 every;
    callback onRun void(UXBackgroundRefresh* r);
    bool running;

    // Asks for run to be called about every `seconds` (at the system's choice of moment), under the
    // identifier ident (reverse-DNS, as "com.example.mail.fetch").  0 where the platform has none here.
    static UXBackgroundRefresh* start(u8* ident, i32 seconds, callback run void(UXBackgroundRefresh* r))
        {
        callback f i32(u8* id, i32 secs, pointer peer) = &gDriver.bgStart;
        if (!f)
            {
            return (UXBackgroundRefresh*)0;
            }
        UXBackgroundRefresh* r = new UXBackgroundRefresh();
        r.ident = String.withCString(ident);
        r.every = seconds;
        r.onRun = run;
        r.running = false;
        if (gBgRefreshes == (Array<UXBackgroundRefresh>*)0)
            {
            gBgRefreshes = new Array();
            }
        gBgRefreshes.add(r); // held: the system calls back long after
        if (f(r.ident.cString(), seconds, (pointer)r) == (i32)0)
            {
            gBgRefreshes.removeAt((u32)((i32)gBgRefreshes.count() - (i32)1));
            return (UXBackgroundRefresh*)0;
            }
        return r;
        }
    // The work is done (newData: it found something); the system may let the app sleep again.
    void done(bool newData)
        {
        if (!running)
            {
            return;
            }
        running = false;
        callback f void(pointer peer, i32 ok) = &gDriver.bgDone;
        if (f)
            {
            f((pointer)self, newData ? (i32)1 : (i32)0);
            }
        }
    // No more runs.
    void stop(void)
        {
        callback f void(u8* id) = &gDriver.bgStop;
        if (f)
            {
            f(ident.cString());
            }
        if (gBgRefreshes != (Array<UXBackgroundRefresh>*)0)
            {
            for (u16 k = (u16)0; k < gBgRefreshes.count(); k = k + (u16)1)
                {
                if (gBgRefreshes.get(k) == (Object*)self)
                    {
                    gBgRefreshes.removeAt((u32)k);
                    break;
                    }
                }
            }
        }
    bool isRunning(void)
        {
        return running;
        }
    }

Array<UXBackgroundRefresh>* gBgRefreshes;

// For a driver: the system says run now.
void ux_bg_run(pointer peer)
    {
    UXBackgroundRefresh* r = (UXBackgroundRefresh* ?)(Object*)peer;
    if (r == (UXBackgroundRefresh*)0)
        {
        return;
        }
    r.running = true;
    if (r.onRun)
        {
        r.onRun(r);
        }
    }
