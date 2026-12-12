// test_statusline_views.xc — UXStatusLine: the message, the bar and Cancel laid out across the line
// (and again when the line is resized or Cancel comes and goes), the bar's determinate and
// indeterminate states, Cancel calling back, progress posted from another thread reaching the line
// on the main RunLoop, and a status line in a JSON form with its message and progress.
//
// Views need a driver to live in a view tree: the AppKit driver in capture mode (no window shown) on
// macOS, the Win32 driver under Wine on win64.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXStatusLine.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "Thread.xc"
#if !OS_windows
void ux_ak_set_capture(i32 on);
#endif

i32 gFails;
void frame(u8* what, UXView* v, i32 x, i32 y, i32 w, i32 h)
    {
    UXRect f = v.frame();
    if ((i32)f.x == x && (i32)f.y == y && (i32)f.w == w && (i32)f.h == h)
        {
        Stdio.printf("  ok   %s = %d,%d %dx%d\n", what, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h);
        }
    else
        {
        Stdio.printf("  FAIL %s = %d,%d %dx%d (want %d,%d %dx%d)\n", what, (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h, x, y, w, h);
        gFails = gFails + (i32)1;
        }
    }
void check(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && String.withCString(a).equals(String.withCString(b));
    }

i32 gCancels;
void onCancel(UXStatusLine* line)
    {
    gCancels = gCancels + (i32)1;
    }

// a job on another thread, reporting as it goes
class Reporter : Object
    {
    UXStatusLine* line;
    u8 buf[64];
    bool finishing;
    void run(void)
        {
        if (finishing)
            {
            line.postDone((u8*)"480 messages re-encrypted");
            return;
            }
        for (i32 i = (i32)1; i <= (i32)360; i = i + (i32)1)
            {
            // a message in a buffer this thread reuses: the line must have its own copy
            buf[0] = (u8)'R';
            buf[1] = (u8)'e';
            buf[2] = (u8)'-';
            buf[3] = (u8)0;
            line.postProgress((i64)i, (i64)480, (u8*)"Re-encrypting messages");
            }
        line.postText(&buf[0]);
        buf[0] = (u8)'X';
        }
    }

class Owner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    }
UXView* named(UXRscInstance* ni, u8* name)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && String.withCString(o.name).equals(String.withCString(name)))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }

void main(void)
    {
    gFails = (i32)0;
#if OS_windows
    UXWin32Driver* drv = new UXWin32Driver();
#else
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* drv = new UXAppKitDriver();
#endif
    gDriver = drv;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    drv.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)drv);
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Status", UXGeom.make((i16)0, (i16)0, (i16)600, (i16)400), content);
    app.addWindow(win);

    Stdio.printf("-- a message alone takes the line\n");
    UXStatusLine* st = new UXStatusLine();
    content.addSubview(st, UXGeom.make((i16)0, (i16)360, (i16)600, (i16)28));
    u8 msg[32];
    msg[0] = (u8)'R'; msg[1] = (u8)'e'; msg[2] = (u8)'a'; msg[3] = (u8)'d'; msg[4] = (u8)'y'; msg[5] = (u8)0;
    st.setText(&msg[0]);
    msg[0] = (u8)'X';
    check("the message is the line's own copy", same(st.text(), (u8*)"Ready"));
    frame("the message", st.label, (i32)0, (i32)0, (i32)600, (i32)28);
    check("no bar, no Cancel", st.bar.isHidden() && st.cancelButton.isHidden() && !st.showsProgress());

    Stdio.printf("-- a determinate bar at the end of the line\n");
    st.setProgress((i64)120, (i64)480);
    check("120 of 480 is 250 per mille", st.fractionPerMille() == (i32)250 && !st.isIndeterminate());
    check("the bar's own fraction is the same", st.bar.nativeFractionMille() == (i32)250 && st.bar.nativeIndeterminate() == (i32)0);
    frame("the bar, 160 wide, centred down the line", st.bar, (i32)440, (i32)6, (i32)160, (i32)16);
    frame("the message, up to the bar less the gap", st.label, (i32)0, (i32)0, (i32)432, (i32)28);

    Stdio.printf("-- Cancel after the bar\n");
    gCancels = (i32)0;
    st.setCancellable(&onCancel);
    frame("Cancel at the end", st.cancelButton, (i32)524, (i32)0, (i32)76, (i32)28);
    frame("the bar before it", st.bar, (i32)356, (i32)6, (i32)160, (i32)16);
    frame("the message before that", st.label, (i32)0, (i32)0, (i32)348, (i32)28);
    st.cancelPressed((UXControl*)st.cancelButton);
    check("Cancel calls back", gCancels == (i32)1);

    Stdio.printf("-- resized, the line lays out again\n");
    st.setFrame(UXGeom.make((i16)0, (i16)360, (i16)500, (i16)28));
    frame("Cancel at the new end", st.cancelButton, (i32)424, (i32)0, (i32)76, (i32)28);
    frame("the bar before it", st.bar, (i32)256, (i32)6, (i32)160, (i32)16);

    Stdio.printf("-- a total of 0: the indeterminate bar\n");
    st.setProgress((i64)0, (i64)0);
    check("indeterminate", st.isIndeterminate() && st.bar.nativeIndeterminate() == (i32)1 && st.fractionPerMille() == (i32)0);
    st.setProgress((i64)900, (i64)480);
    check("done past the total is held at the total", st.fractionPerMille() == (i32)1000);

    Stdio.printf("-- from another thread, through the main RunLoop\n");
    Reporter* rp = new Reporter();
    rp.line = st;
    rp.finishing = false;
    Thread* t = Thread.spawn(&rp.run);
    t.join();
    RunLoop.main().runPending();
    check("the last progress posted reached the line: 360 of 480", st.fractionPerMille() == (i32)750 && st.showsProgress());
    check("...and the last text, copied before the thread changed its buffer", same(st.text(), (u8*)"Re-"));
    rp.finishing = true;
    Thread* t2 = Thread.spawn(&rp.run);
    t2.join();
    RunLoop.main().runPending();
    check("postDone: the message, no bar, no Cancel", same(st.text(), (u8*)"480 messages re-encrypted") && !st.showsProgress() && !st.isCancellable()
          && st.bar.isHidden() && st.cancelButton.isHidden());
    frame("...and the message takes the line again", st.label, (i32)0, (i32)0, (i32)500, (i32)28);

    Stdio.printf("-- in a JSON form\n");
    UXRscJson* c = new UXRscJson();
    check("the form compiles", c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Mail\", \"owner\": \"Owner\", \"width\": 600, \"height\": 300, \"views\": [\n"
        "  { \"id\": \"status\", \"class\": \"UXStatusLine\", \"text\": \"Re-encrypting\", \"total\": 480, \"completed\": 48, \"barWidth\": 120, \"bottom\": 0, \"left\": 0, \"right\": 0, \"height\": 28 } ] } ] }"),
                 String.withCString("mail.rsc.json")));
    Data* b = UXRscWriter.write(c.doc);
    UXView* content2 = new UXView();
    UXWindow* win2 = new UXWindow();
    win2.open((u8*)"Mail", UXGeom.make((i16)0, (i16)0, (i16)600, (i16)300), content2);
    app.addWindow(win2);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content2);
    UXStatusLine* fs = (UXStatusLine* ?)(Object*)named(ni, (u8*)"status");
    check("the form's status line is a UXStatusLine", fs != (UXStatusLine*)0);
    if (fs != (UXStatusLine*)0)
        {
        check("its message", same(fs.text(), (u8*)"Re-encrypting"));
        check("its progress: 48 of 480", fs.showsProgress() && fs.fractionPerMille() == (i32)100);
        frame("its bar, 120 wide at the end", fs.bar, (i32)480, (i32)6, (i32)120, (i32)16);
        }

    Stdio.printf(gFails == (i32)0 ? "PASS: UXStatusLine\n" : "FAIL: %d check(s)\n", gFails);
    }
