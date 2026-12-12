// test_appkit_scroll_follow.xc -- native controls inside a scrolled UXScrollView document follow the
// scroll on AppKit: a text field, a button and a text view, read back where they are on screen after
// the document scrolls down and back, and after the next display pass (which re-places controls).
// Run in capture mode (UX_SCROLL_FOLLOW_CAPTURE=1) and in a real window (run_appkit_scroll_follow.sh).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXScrollView.xc"
#import "UXControl.xc"
#import "UXTextView.xc"
#import "UXGeometry.xc"

extern i32 ux_ak_test_control_window_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);
extern void ux_ak_set_capture(i32 on);
u8* getenv(u8* name);

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
i32 screenY(UXWindow* w, UXView* v)
    {
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 ww = (i32)0;
    i32 hh = (i32)0;
    if (ux_ak_test_control_window_frame(w.handle, (i32)v.index, &x, &y, &ww, &hh) == (i32)0)
        {
        return (i32)-99999;
        }
    return y;
    }

class Ctl : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        UXWindow* win = new UXWindow();
        UXView* content = new UXView();
        a.addWindow(win);
        win.open((u8*)"ScrollFollow", UXGeom.make((i16)40, (i16)40, (i16)420, (i16)420), content);
        UXScrollView* sv = new UXScrollView();
        content.addSubview(sv, UXGeom.make((i16)17, (i16)50, (i16)360, (i16)300));
        sv.setDocumentHeight((i32)900);
        UXTextField* f = new UXTextField();
        sv.document().addSubview(f, UXGeom.make((i16)10, (i16)120, (i16)200, (i16)24));
        UXButton* b = new UXButton();
        b.setTitle((u8*)"Press");
        sv.document().addSubview(b, UXGeom.make((i16)10, (i16)170, (i16)120, (i16)28));
        UXTextView* tv = new UXTextView();
        sv.document().addSubview(tv, UXGeom.make((i16)10, (i16)220, (i16)300, (i16)80));
        tv.setText((u8*)"Some text in a native text view.");
        win.tree.finalise();
        win.displayAll();
        win.displayAll();
        i32 f0 = screenY(win, f);
        i32 b0 = screenY(win, b);
        i32 t0 = screenY(win, tv);
        Stdio.printf("  (at the top: field %d, button %d, text view %d)\n", f0, b0, t0);
        ck(f0 > (i32)-99999 && b0 > (i32)-99999 && t0 > (i32)-99999, "the three native controls exist");
        sv.scrollTo((i16)60);
        win.displayAll();
        win.displayAll(); // a later pass, which re-places the controls
        i32 s = sv.scrollPx();
        i32 f1 = screenY(win, f);
        i32 b1 = screenY(win, b);
        i32 t1 = screenY(win, tv);
        Stdio.printf("  (scrolled %d: field %d, button %d, text view %d)\n", s, f1, b1, t1);
        ck(s == (i32)60, "the document scrolled by 60");
        ck(f1 == f0 - s, "the text field moved up with the scroll");
        ck(b1 == b0 - s, "the button moved up with the scroll");
        ck(t1 == t0 - s, "the text view moved up with the scroll");
        sv.scrollTo((i16)0);
        win.displayAll();
        win.displayAll();
        ck(screenY(win, f) == f0 && screenY(win, b) == b0 && screenY(win, tv) == t0, "...and back where they were when scrolled back");
        a.stop();
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    u8* cap = getenv((u8*)"UX_SCROLL_FOLLOW_CAPTURE");
    bool capture = cap != (u8*)0 && cap[0] == (u8)49;
    if (capture)
        {
        ux_ak_set_capture((i32)1);
        }
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    if (!capture)
        {
        d.setInteractive(true);
        }
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    app.setDelegate(new Ctl());
    app.run();
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: native controls follow a scrolled document (%s)\n", capture ? (u8*)"capture" : (u8*)"window");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
