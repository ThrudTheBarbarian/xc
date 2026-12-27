// test_quit_question.xc — may the app quit now? (run_appkit_quit_question.sh, run_win32_quit_question.sh)
// UXApplicationDelegate.applicationShouldQuit is asked before the user's Quit, the session's end and the
// close of the last window, and its answer holds: now, cancel, or later (replyToQuit).
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#if OS_macos
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_should_close(i32 handle);
void ux_ak_run_for(i32 ms);
#endif

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Asker : Object<UXApplicationDelegate>
    {
    i32 answer;
    i32 asked;
    i32 lastReason;
    i32 applicationDidStart(UXApplication* app)
        {
        return (i32)0;
        }
    i32 applicationShouldQuit(UXApplication* app, i32 reason)
        {
        asked = asked + (i32)1;
        lastReason = reason;
        return answer;
        }
    }
// A delegate from before the question: it never answers, and the app quits as it always did.
class Plain : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        return (i32)0;
        }
    }
UXWindow* openWin(UXApplication* app, u8* title)
    {
    UXWindow* w = new UXWindow();
    w.open(title, UXGeom.make((i32)40, (i32)40, (i32)200, (i32)120), new UXView());
    app.addWindow(w);
    w.displayAll();
    return w;
    }
// the close box, as the platform hands it over: a tagged close for that window
void closeBox(UXApplication* app, UXWindow* w)
    {
#if OS_macos
    ux_ak_test_should_close(w.handle);
    ux_ak_run_for((i32)50);
#else
    UXEvent ev;
    ev.kind = (u8)UXEventClose;
    ev.handle = w.handle;
    app.dispatchEvent(&ev);
#endif
    }
void main(void)
    {
#if OS_macos
    ux_ak_set_capture((i32)1);
#endif
    UXApplication* app = new UXApplication();
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    gApp = app;
    app.running = true;
    Asker* a = new Asker();

    // no delegate, and a delegate without the method: quit now, as before
    ck(app.askQuit((i32)UX_QUIT_REASON_USER) == (i32)UX_QUIT_NOW, "no delegate: the app quits now");
    app.setDelegate((UXApplicationDelegate*)new Plain());
    ck(app.askQuit((i32)UX_QUIT_REASON_USER) == (i32)UX_QUIT_NOW, "a delegate without applicationShouldQuit: the app quits now");
    app.setDelegate((UXApplicationDelegate*)a);

    // the last window's close asks; a cancel keeps the window and the app
    UXWindow* w = openWin(app, (u8*)"Inbox");
    a.answer = (i32)UX_QUIT_CANCEL;
    closeBox(app, w);
    ck(a.asked == (i32)1 && a.lastReason == (i32)UX_QUIT_REASON_LAST_WINDOW, "the last window's close asks, with its reason");
    ck(w.isOpen() && app.isRunning(), "...a cancel keeps the window open and the app running");

    // a second window open: closing one is not the end of the app, so nothing is asked
    UXWindow* w2 = openWin(app, (u8*)"New Message");
    closeBox(app, w2);
    ck(a.asked == (i32)1 && !w2.isOpen() && w.isOpen(), "not the last window: it closes, nothing asked");

    // later: the window waits for replyToQuit; no closes it never, yes closes it and ends the app
    a.answer = (i32)UX_QUIT_LATER;
    closeBox(app, w);
    ck(w.isOpen() && app.isQuitPending(), "a later answer: the window waits, the question is open");
    closeBox(app, w);
    ck(a.asked == (i32)2, "...asked again while open: the delegate is not asked twice");
    app.replyToQuit(false);
    ck(w.isOpen() && app.isRunning() && !app.isQuitPending(), "replyToQuit(false): the window stays, the app goes on");
    closeBox(app, w);
    app.replyToQuit(true);
    ck(!w.isOpen() && !app.isRunning(), "replyToQuit(true): the window closes, the app ends");
    app.replyToQuit(true);
    ck(true, "replyToQuit with no question open: nothing");

    // a window that stays: setQuitsWhenLastWindowCloses(false) means the close is not the end
    app.running = true;
    app.setQuitsWhenLastWindowCloses(false);
    i32 before = a.asked;
    UXWindow* w3 = openWin(app, (u8*)"Inbox");
    closeBox(app, w3);
    ck(a.asked == before && !w3.isOpen() && app.isRunning(), "the app stays without windows: closing the last asks nothing");
    app.setQuitsWhenLastWindowCloses(true);

    // the platform's own question (AppKit's applicationShouldTerminate:, Win32's WM_QUERYENDSESSION)
    UXWindow* w4 = openWin(app, (u8*)"Inbox");
    a.answer = (i32)UX_QUIT_CANCEL;
#if OS_macos
    ck(ux_ak_test_should_terminate((i32)UX_QUIT_REASON_USER) == (i32)1 && a.lastReason == (i32)UX_QUIT_REASON_USER,
       "AppKit's Quit asks the app, and a cancel answers NSTerminateCancel");
    a.answer = (i32)UX_QUIT_NOW;
    ck(ux_ak_test_should_terminate((i32)UX_QUIT_REASON_SESSION) == (i32)0 && a.lastReason == (i32)UX_QUIT_REASON_SESSION,
       "...the session's end, with its reason; now answers NSTerminateNow");
    a.answer = (i32)UX_QUIT_LATER;
    ck(ux_ak_test_should_terminate((i32)UX_QUIT_REASON_USER) == (i32)2 && app.isQuitPending(), "...later answers NSTerminateLater");
    app.replyToQuit(false);
    ck(!app.isQuitPending() && app.isRunning(), "...and replyToQuit(false) keeps the app");
#elif OS_windows
    UXWin32Driver* wd = (UXWin32Driver*)gDriver;
    ck(wd.testQueryEndSession() == (i32)0 && a.lastReason == (i32)UX_QUIT_REASON_SESSION, "the session's end asks, and a cancel keeps it from ending");
    ck(!wd.testQuitBlocked(), "...with no block left behind");
    a.answer = (i32)UX_QUIT_NOW;
    ck(wd.testQueryEndSession() == (i32)1, "...now lets it end");
    a.answer = (i32)UX_QUIT_LATER;
    app.setQuitReason((u8*)"Sending 2 messages");
    ck(wd.testQueryEndSession() == (i32)0 && wd.testQuitBlocked() && app.isQuitPending(), "...later blocks it, with the app's reason");
    app.replyToQuit(false);
    ck(!wd.testQuitBlocked() && app.isRunning(), "...replyToQuit(false) lifts the block, the app goes on");
    a.answer = (i32)UX_QUIT_LATER;
    wd.testQueryEndSession();
    app.replyToQuit(true);
    ck(!wd.testQuitBlocked() && !app.isRunning(), "...replyToQuit(true) lifts it and ends the app");
#endif
    w4.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: may the app quit\n" : "FAIL: %d check(s)\n", gFails);
    }
