// test_web_notify.xc — UXNotifier in a real browser (run_web_notify.sh: headless Chrome, the worker run
// loop, notifications granted to the page beforehand as a user's Allow would).  The permission reads
// granted; asking answers granted; a post is a Notification on the page; the app badge is taken; the user
// opening the notification (the page plays the click) reaches the app with its ident; a removed one goes.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXNotifier.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Ctl : Object
    {
    void answered(i32 state)
        {
        ck(state == (i32)UX_NOTIFY_GRANTED, "asking answers granted (the user allowed it)");
        ck(UXNotifier.post((u8*)"mail-4711", (u8*)"Alice", (u8*)"Lunch on Friday?"), "a post is shown");
        ck(UXNotifier.setBadge((i32)5), "the app badge is taken");
        Stdio.printf("STEP posted\n");
        }
    void opened(u8* ident)
        {
        ck(String.withCString(ident).equals(String.withCString((u8*)"mail-4711")), "the user opening it reaches the app with its ident");
        UXNotifier.post((u8*)"mail-4712", (u8*)"Bob", (u8*)"Minutes");
        UXNotifier.remove((u8*)"mail-4712");
        UXNotifier.setBadge((i32)0);
        // buttons: a page's Notification takes no actions (only a service worker's does), so none here;
        // a post in a category still shows, plainly
        ck(!UXNotifier.supportsActions(), "no buttons on a page's notifications");
        UXNotifyCategory* cat = UXNotifyCategory.make((u8*)"alert.release");
        cat.add((u8*)"fine", (u8*)"I'm fine", (i32)0);
        ck(!UXNotifier.registerCategory(cat), "registering a category reports false");
        ck(UXNotifier.postInCategory((u8*)"alert-1", (u8*)"Release", (u8*)"Are you all right?", (u8*)"alert.release"), "a post in it still shows, without buttons");
        UXNotifier.remove((u8*)"alert-1");
        Stdio.printf("STEP removed\n");
        Stdio.printf(gFails == (i32)0 ? "PASS: notifications in a browser\n" : "FAIL: %d check(s)\n", gFails);
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        return (i32)0;
        }
    }
Ctl* gCtl;
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mail", UXGeom.make((i16)0, (i16)0, (i16)400, (i16)300), new UXView());
    app.addWindow(win);
    gCtl = new Ctl();
    ck(UXNotifier.permission() == (i32)UX_NOTIFY_GRANTED, "the permission reads granted");
    UXNotifier.setOnOpen(&gCtl.opened);
    UXNotifier.requestPermission(&gCtl.answered);
    app.setDelegate(new Starter());
    app.run();
    }
