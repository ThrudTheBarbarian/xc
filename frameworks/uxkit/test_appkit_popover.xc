// test_appkit_popover.xc — UXWindow.openPopover on AppKit (run_appkit_popover.sh, interactive): an
// NSPopover pointing at a rect in its parent, holding a small view tree (a label and a disclosure); the
// user closing it (a click outside, Esc) closes its window and tells the app; one closed from code goes
// quietly, and the parent and the app go on.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXDisclosure.xc"

i32 ux_ak_test_popover_shown(i32 handle);
void ux_ak_test_popover_dismiss(i32 handle);
i32 ux_ak_test_popover_frames(i32 handle, i32* px, i32* py, i32* ax, i32* ay);
i32 ux_ak_quit(void);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class RedStrip : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)220, (i32)30, (i32)30);
        }
    }
class Starter : Object<UXApplicationDelegate>
    {
    i32 closes;
    void closed(UXWindow* w)
        {
        closes = closes + (i32)1;
        }
    UXWindow* bubble(UXApplication* app, UXWindow* parent, UXRect anchor)
        {
        UXView* body = new UXView();
        UXWindow* pop = new UXWindow();
        pop.setOnSheetClose(&self.closed);
        pop.openPopover(UXGeom.make((i16)0, (i16)0, (i16)260, (i16)110), body, parent, anchor, (i32)UX_EDGE_BOTTOM);
        app.addWindow(pop);
        UXLabel* words = new UXLabel();
        words.setText((u8*)"Their key has arrived.");
        body.addSubview(words, UXGeom.make((i16)12, (i16)12, (i16)236, (i16)20));
        body.addSubview(new RedStrip(), UXGeom.make((i16)0, (i16)96, (i16)260, (i16)14));
        UXDisclosure* more = new UXDisclosure();
        more.setTitle((u8*)"Technical summary");
        body.addSubview(more, UXGeom.make((i16)12, (i16)40, (i16)200, (i16)20));
        pop.displayAll();
        return pop;
        }
    i32 applicationDidStart(UXApplication* app)
        {
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Contact", UXGeom.make((i16)80, (i16)80, (i16)460, (i16)360), content);
        app.addWindow(win);
        UXButton* line = new UXButton();
        line.setTitle((u8*)"Why?");
        UXRect anchor = UXGeom.make((i16)40, (i16)60, (i16)80, (i16)28);
        content.addSubview(line, anchor);
        win.displayAll();
        UXWindow* pop = self.bubble(app, win, anchor);
        ck(pop.isPopover && pop.isSheet() && !win.isSheet(), "openPopover makes a popover over its parent");
        ck(ux_ak_test_popover_shown(pop.handle) != (i32)0, "an NSPopover shows");
        i32 px = (i32)0;
        i32 py = (i32)0;
        i32 ax = (i32)0;
        i32 ay = (i32)0;
        ux_ak_test_popover_frames(pop.handle, &px, &py, &ax, &ay);
        Stdio.printf("  (popover window top-left %d,%d; anchor %d,%d)\n", px, py, ax, ay);
        ck(py >= ay + (i32)anchor.h - (i32)4 && px < ax + (i32)anchor.w && px + (i32)260 > ax, "...pointing at its anchor from below it");
        UXImage* img = pop.snapshot((UXRect*)0);
        u32 px0 = img != (UXImage*)0 ? img.pixelRaw((i32)20, (i32)100) : (u32)0;
        Stdio.printf("  (snapshot %dx%d; the red strip reads %06x)\n", img != (UXImage*)0 ? img.w : (i32)0, img != (UXImage*)0 ? img.h : (i32)0, (i32)(px0 & (u32)$FFFFFF));
        ck(img != (UXImage*)0 && img.w == (i32)260 && img.h == (i32)110 && ((px0 >> (u32)16) & (u32)255) > (u32)180 && ((px0 >> (u32)8) & (u32)255) < (u32)90,
           "its snapshot is its content, at the size asked");
        // resized live (its disclosure opened, say): the popover and its content take the new size
        pop.setFrame((i32)0, (i32)0, (i32)260, (i32)160);
        UXImage* big = pop.snapshot((UXRect*)0);
        Stdio.printf("  (after setFrame: snapshot %dx%d)\n", big != (UXImage*)0 ? big.w : (i32)0, big != (UXImage*)0 ? big.h : (i32)0);
        ck(big != (UXImage*)0 && big.w == (i32)260 && big.h == (i32)160 && ux_ak_test_popover_shown(pop.handle) != (i32)0, "setFrame resizes it live, still showing");
        // the user closes it (a click outside, Esc)
        i32 h = pop.handle;
        ux_ak_test_popover_dismiss(h);
        ck(closes == (i32)1 && !pop.isOpen() && ux_ak_test_popover_shown(h) == (i32)0, "the user closing it closes its window and tells the app");
        ck(win.isOpen() && app.windows.count() == (u16)1, "...and the parent stays open");
        ck(ux_ak_quit() == (i32)0, "...and the app keeps running (closing its window is not the user's close box)");
        // one closed from code: quietly
        UXWindow* pop2 = self.bubble(app, win, anchor);
        i32 h2 = pop2.handle;
        app.closeWindow(pop2);
        ck(closes == (i32)2 && ux_ak_test_popover_shown(h2) == (i32)0, "one closed from code closes, and tells the app once");
        ck(win.isOpen() && app.windows.count() == (u16)1, "...the parent and the app go on");
        ck(ux_ak_quit() == (i32)0, "...and AppKit was not asked to quit");
        Stdio.printf(gFails == (i32)0 ? "PASS: popovers (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        app.stop();
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Starter* s = new Starter();
    app.setDelegate(s);
    app.run();
    }
