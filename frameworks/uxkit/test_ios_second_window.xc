// test_ios_second_window.xc — a second window on iOS, made as an app makes one (new UXWindow, open,
// app.addWindow) over a first: its filled buttons are enabled and drawn in the tint, not greyed, on
// screen and in UXWindow.snapshot; its UXHTMLView's page is in the snapshot; and the first window
// works again once the second closes.  run_ios_second_window.sh also takes a simulator screenshot.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXHTMLView.xc"
#import "UXGeometry.xc"
#import "UXImage.xc"

extern i32 ux_ios_test_control_tint(i32 handle, i32 node, u8* out, i32 cap);
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern u8* getenv(u8* name);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool has(u8* s, u8* p)
    {
    i32 i = (i32)0;
    while (s[i] != (u8)0)
        {
        if (UXHTMLView.starts(&s[i], p))
            {
            return true;
            }
        i = i + (i32)1;
        }
    return false;
    }

UXApplication* gApp1;
UXWindow* gFirst;
UXWindow* gSecond;
UXButton* gGo;
UXButton* gBack;
UXButton* gReply;
UXHTMLView* gHv;
UXWindow* gSheet;
i32 gSw = 0;
i32 gSh = 0;

// The tint state of a button, printed; true when it is enabled and not dimmed.
bool tintOk(UXWindow* w, UXButton* b, u8* name)
    {
    u8 out[256];
    ux_ios_test_control_tint(w.handle, (i32)b.index, &out[0], (i32)256);
    Stdio.printf("  (%s: %s)\n", name, &out[0]);
    return has(&out[0], (u8*)"en=1 ") && !has(&out[0], (u8*)"tam=2");
    }
// Blue: the filled button's accent, not the grey of a disabled one.
bool blue(u32 p)
    {
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 g = (i32)((p >> (u32)8) & (u32)255);
    i32 bb = (i32)(p & (u32)255);
    return bb > (i32)180 && r < (i32)80 && bb - g > (i32)60;
    }
// The button's centre in a snapshot of its window.
u32 centre(UXImage* img, u8* name, i32 x, i32 y)
    {
    u32 p = img.px[(y + (i32)6) * img.w + x + (i32)8];
    Stdio.printf("  (pixel at the centre of %s: %08x)\n", name, p);
    return p;
    }
// Dark text somewhere in the HTML view's rectangle: the page is drawn.
i32 darkIn(UXImage* img, i32 x0, i32 y0, i32 w, i32 h)
    {
    i32 n = (i32)0;
    for (i32 y = y0; y < y0 + h && y < img.h; y = y + (i32)1)
        {
        for (i32 x = x0; x < x0 + w && x < img.w; x = x + (i32)1)
            {
            u32 p = img.px[y * img.w + x];
            if (((p >> (u32)16) & (u32)255) < (u32)100 && ((p >> (u32)8) & (u32)255) < (u32)100 && (p & (u32)255) < (u32)100)
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
    }

void finish(void)
    {
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }

// Nothing left presented over the app (a sheet whose dismissal was lost would stay, dimming it).
bool nothingPresented(UXWindow* w, UXButton* b)
    {
    u8 out[256];
    ux_ios_test_control_tint(w.handle, (i32)b.index, &out[0], (i32)256);
    return has(&out[0], (u8*)"presented=0");
    }

void afterClose(void)
    {
    ck(nothingPresented(gFirst, gGo), "after the second closes, nothing is left presented over the app");
    ck(tintOk(gFirst, gGo, (u8*)"Go"), "after the second closes, the first window's button is enabled and not dimmed");
    UXImage* img = gFirst.snapshot((UXRect*)0);
    ck(img != (UXImage*)0 && blue(centre(img, (u8*)"Go", (i32)20, (i32)20)), "after the second closes, the first window's button is blue in its snapshot");
    Stdio.printf(gFails == (i32)0 ? "PASS: a second window on iOS\n" : "FAIL: %d check(s)\n", gFails);
    ux_ios_test_call_later((pointer)&finish, (i32)300);
    }

void closeSecond(void)
    {
    gApp1.closeWindow(gSecond);
    if (gSheet != (UXWindow*)0)
        {
        gApp1.closeWindow(gSheet);
        gSheet = (UXWindow*)0;
        }
    ux_ios_test_call_later((pointer)&afterClose, (i32)500);
    }

void checks(void)
    {
    ck(gBack.isEnabled() && gReply.isEnabled(), "the toolkit has the second window's buttons enabled");
    ck(tintOk(gSecond, gBack, (u8*)"Back"), "native: Back is enabled and not dimmed");
    ck(tintOk(gSecond, gReply, (u8*)"Reply"), "native: Reply is enabled and not dimmed");
    UXImage* img = gSecond.snapshot((UXRect*)0);
    ck(img != (UXImage*)0, "the second window has a snapshot");
    if (img != (UXImage*)0)
        {
        ck(blue(centre(img, (u8*)"Back", (i32)20, (i32)20)), "snapshot: Back is blue");
        ck(blue(centre(img, (u8*)"Reply", (i32)140, (i32)20)), "snapshot: Reply is blue");
        i32 dark = darkIn(img, (i32)20, (i32)80, (i32)300, (i32)100);
        Stdio.printf("  (dark pixels in the HTML view: %d)\n", dark);
        ck(dark > (i32)20, "snapshot: the HTML view's page is drawn");
        }
    Stdio.printf("READY for a screenshot\n");
    ux_ios_test_call_later((pointer)&closeSecond, (i32)2500);
    }

void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    gDriver.boot(&gSw, &gSh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gApp1 = app;

    // the first window, as an app's main window
    UXView* c1 = new UXView();
    gFirst = new UXWindow();
    gFirst.open((u8*)"First", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c1);
    app.addWindow(gFirst);
    gGo = new UXButton();
    gGo.setTitle((u8*)"Go");
    c1.addSubview(gGo, UXGeom.make((i16)20, (i16)20, (i16)100, (i16)44));
    gFirst.tree.finalise();
    gFirst.displayAll();

    u8* variant = getenv((u8*)"UX_VARIANT");
    if (variant != (u8*)0 && has(variant, (u8*)"popover"))
        {
        // a popover (a half sheet on a phone) opened, left to show, then closed and the second window
        // opened and photographed in one turn, with no return to the run loop between
        gSheet = new UXWindow();
        gSheet.openPopover(UXGeom.make((i16)0, (i16)0, (i16)300, (i16)200), new UXView(), gFirst, UXGeom.make((i16)20, (i16)20, (i16)100, (i16)44), (i32)UX_EDGE_BOTTOM);
        app.addWindow(gSheet);
        if (has(variant, (u8*)"turn"))
            {
            // all in one turn: the popover opened, photographed and closed before it is even up
            UXImage* shot = gSheet.snapshot((UXRect*)0);
            Stdio.printf("  (the popover photographed: %s)\n", shot != (UXImage*)0 ? (u8*)"yes" : (u8*)"no");
            closePopoverThenSecond();
            return;
            }
        ux_ios_test_call_later((pointer)&closePopoverThenSecond, (i32)1200);
        return;
        }
    if (variant != (u8*)0)
        {
        Stdio.printf("variant %s\n", variant);
        gSheet = new UXWindow();
        gSheet.openSheet((u8*)"Sheet", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)300), new UXView(), gFirst, (i32)UX_SHEET_FULL);
        app.addWindow(gSheet);
        if (has(variant, (u8*)"closed"))
            {
            ux_ios_test_call_later((pointer)&closeSheetThenSecond, (i32)800);
            return;
            }
        }
    openSecond();
    }

void closePopoverThenSecond(void)
    {
    gSheet.close();
    gSheet = (UXWindow*)0;
    openSecond();
    ck(tintOk(gSecond, gBack, (u8*)"Back, in the turn the popover closed"), "in the turn the popover closed: Back is enabled and not dimmed");
    UXImage* img = gSecond.snapshot((UXRect*)0);
    ck(img != (UXImage*)0 && blue(centre(img, (u8*)"Back", (i32)20, (i32)20)), "in the turn the popover closed: Back is blue in the snapshot");
    }

void closeSheetThenSecond(void)
    {
    gApp1.closeWindow(gSheet);
    gSheet = (UXWindow*)0;
    openSecond();
    }

void openSecond(void)
    {
    UXApplication* app = gApp1;
    // the second, made the same way over it: two buttons and a message
    UXView* c2 = new UXView();
    gSecond = new UXWindow();
    gSecond.open((u8*)"Reader", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c2);
    app.addWindow(gSecond);
    gBack = new UXButton();
    gBack.setTitle((u8*)"Back");
    c2.addSubview(gBack, UXGeom.make((i16)20, (i16)20, (i16)100, (i16)44));
    gReply = new UXButton();
    gReply.setTitle((u8*)"Reply");
    c2.addSubview(gReply, UXGeom.make((i16)140, (i16)20, (i16)100, (i16)44));
    gHv = new UXHTMLView();
    gHv.setHTML((u8*)"<html><body style=\"font-size:40px;color:black\"><p>Hello. Hello. Hello.</p></body></html>");
    c2.addSubview(gHv, UXGeom.make((i16)20, (i16)80, (i16)300, (i16)200));
    gSecond.tree.finalise();
    gSecond.displayAll();
    u8* v = getenv((u8*)"UX_VARIANT");
    if (v != (u8*)0 && has(v, (u8*)"now"))
        {
        UXImage* img = gSecond.snapshot((UXRect*)0);
        i32 dark = darkIn(img, (i32)20, (i32)80, (i32)300, (i32)100);
        Stdio.printf("  (at once: dark pixels in the HTML view: %d)\n", dark);
        ck(dark > (i32)20, "snapshot in the turn the page was set: the HTML view's page is drawn");
        }
    ux_ios_test_call_later((pointer)&checks, (i32)1500);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
