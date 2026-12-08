// test_appkit_notify_shown.xc — a notification that really shows, on macOS: run from an app bundle (the
// notification centre needs a bundle identifier), it asks for the permission (the first run shows the
// system's prompt, which a person answers once; macOS remembers it for the bundle), posts, finds it
// delivered in the notification centre, removes it and finds it gone.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXBanner.xc"
#import "UXNotifier.xc"

i32 ux_ak_test_notify_delivered(u8* ident);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXApplication* gA;
class Starter : Object<UXApplicationDelegate>
    {
    void answered(i32 state)
        {
        Stdio.printf("  (permission answer %d)\n", state);
        ck(state == (i32)UX_NOTIFY_GRANTED, "the permission is granted");
        if (state == (i32)UX_NOTIFY_GRANTED)
            {
            ck(UXNotifier.post((u8*)"uxkit-shown", (u8*)"UXKit", (u8*)"A notification from the test"), "a post is taken");
            for (i32 k = (i32)0; k < (i32)30 && ux_ak_test_notify_delivered((u8*)"uxkit-shown") != (i32)1; k = k + (i32)1)
                {
                gA.pump((i32)100);
                }
            ck(ux_ak_test_notify_delivered((u8*)"uxkit-shown") == (i32)1, "it is delivered to the notification centre");
            UXNotifier.remove((u8*)"uxkit-shown");
            for (i32 k = (i32)0; k < (i32)30 && ux_ak_test_notify_delivered((u8*)"uxkit-shown") != (i32)0; k = k + (i32)1)
                {
                gA.pump((i32)100);
                }
            ck(ux_ak_test_notify_delivered((u8*)"uxkit-shown") == (i32)0, "removed, it is gone");
            }
        Stdio.printf(gFails == (i32)0 ? "PASS: a notification shows (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        gA.stop();
        }
    i32 applicationDidStart(UXApplication* app)
        {
        gA = app;
        UXWindow* win = new UXWindow();
        // the window says what to do: macOS asks in a notification banner at the top right of the
        // screen (Options, then Allow), easy to miss beside an empty window
        UXBanner* say = new UXBanner();
        say.setLevel((i32)UX_BANNER_INFO);
        say.setText((u8*)"UXKit notification test: macOS is asking at the top right of the screen. Click Options there, then Allow. This window closes by itself.");
        win.open((u8*)"UXKit Notify Test", UXGeom.make((i16)60, (i16)60, (i16)380, (i16)90), say);
        app.addWindow(win);
        Stdio.printf("  (permission before asking %d)\n", UXNotifier.permission());
        UXNotifier.requestPermission(&self.answered);
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    app.setDelegate(new Starter());
    app.run();
    }
