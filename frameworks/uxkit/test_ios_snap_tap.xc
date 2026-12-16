// test_ios_snap_tap.xc — two things an app's tour photographs or taps on iOS.
//  (a) A pop-up and a segmented control filled AFTER the window's first draw, and photographed in the
//      same turn of the run loop: UXWindow.snapshot runs the pending display pass first, so the
//      picture has the new titles, as the screen does a pass later.
//  (b) A native text field pressed through the toolkit (UXWindow.dispatchMouse, as a test or a replay
//      does) and through UIKit (a real tap): either way it becomes the window's first responder and
//      keeps it.
// run_ios_snap_tap.sh builds, installs and runs it in the simulator.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXPopUpButton.xc"
#import "UXSegmentedControl.xc"
#import "UXEvent.xc"
#import "UXGeometry.xc"
#import "UXImage.xc"

extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern void ux_ios_post_click(i32 handle, i32 x, i32 y);
extern i32 ux_ios_test_has_focus(i32 handle, i32 node);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

UXWindow* gWin;
UXPopUpButton* gPop;
UXSegmentedControl* gSeg;
UXTextField* gTo;
UXTextField* gSubject;
UXWindow* gCompose;
UXTextField* gCcTo;
i32 gSw = 0;
i32 gSh = 0;
i32 gPopEmpty = 0;
i32 gSegEmpty = 0;
i32 gPopNow = 0;
i32 gSegNow = 0;

// Ink in a rectangle of a snapshot: pixels well away from a light background.
i32 inkIn(UXImage* img, i32 x0, i32 y0, i32 w, i32 h)
    {
    if (img == (UXImage*)0)
        {
        return (i32)-1;
        }
    i32 n = (i32)0;
    for (i32 y = y0; y < y0 + h && y < img.h; y = y + (i32)1)
        {
        for (i32 x = x0; x < x0 + w && x < img.w; x = x + (i32)1)
            {
            u32 p = img.px[y * img.w + x];
            u32 r = (p >> (u32)16) & (u32)255;
            u32 g = (p >> (u32)8) & (u32)255;
            u32 b = p & (u32)255;
            if (r < (u32)170 || g < (u32)170 || b < (u32)170)
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
    }

UXEvent* press(u8 kind, i32 x, i32 y)
    {
    UXEvent* ev = new UXEvent();
    ev.kind = kind;
    ev.x = (i16)x;
    ev.y = (i16)y;
    return ev;
    }

void testBody(void)
    {
    ux_ios_test_watchdog((i32)60000, (i32)2);
    gDriver.boot(&gSw, &gSh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;

    UXView* c = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"Settings", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c);
    app.addWindow(gWin);
    gPop = new UXPopUpButton();
    c.addSubview(gPop, UXGeom.make((i16)20, (i16)80, (i16)220, (i16)44));
    gSeg = new UXSegmentedControl();
    c.addSubview(gSeg, UXGeom.make((i16)20, (i16)140, (i16)220, (i16)36));
    gTo = new UXTextField();
    c.addSubview(gTo, UXGeom.make((i16)20, (i16)200, (i16)260, (i16)40));
    gSubject = new UXTextField();
    c.addSubview(gSubject, UXGeom.make((i16)20, (i16)260, (i16)260, (i16)40));
    gWin.tree.finalise();
    gWin.displayAll();
    ux_ios_test_call_later((pointer)&fillThenShoot, (i32)1000);
    }

// (a) After the first draw has reached the screen: the empty controls' ink, then filled and
// photographed in one turn.
void fillThenShoot(void)
    {
    UXImage* empty = gWin.snapshot((UXRect*)0);
    gPopEmpty = inkIn(empty, (i32)20, (i32)80, (i32)220, (i32)44);
    gSegEmpty = inkIn(empty, (i32)20, (i32)140, (i32)220, (i32)36);
    gPop.addItem((u8*)"General", (i32)0);
    gPop.addItem((u8*)"Accounts", (i32)1);
    gPop.addItem((u8*)"Rules", (i32)2);
    gPop.selectByTag((i32)0);
    gSeg.addSegment((u8*)"Mail", (i32)0);
    gSeg.addSegment((u8*)"Chat", (i32)1);
    gSeg.selectSegment((i32)0);
    UXImage* now = gWin.snapshot((UXRect*)0);
    gPopNow = inkIn(now, (i32)20, (i32)80, (i32)220, (i32)44);
    gSegNow = inkIn(now, (i32)20, (i32)140, (i32)220, (i32)36);
    Stdio.printf("  (pop-up ink: empty %d, same turn %d; segmented: empty %d, same turn %d)\n", gPopEmpty, gPopNow, gSegEmpty, gSegNow);
    ck(gPopNow > gPopEmpty + (i32)40, "a pop-up filled after the first draw has its title in a same-turn snapshot");
    ck(gSegNow > gSegEmpty + (i32)40, "a segmented control filled after the first draw has its segments in a same-turn snapshot");
    ux_ios_test_call_later((pointer)&afterTurn, (i32)800);
    }

// What the screen shows a pass later: the same-turn picture had it already.
void afterTurn(void)
    {
    UXImage* later = gWin.snapshot((UXRect*)0);
    i32 pl = inkIn(later, (i32)20, (i32)80, (i32)220, (i32)44);
    i32 sl = inkIn(later, (i32)20, (i32)140, (i32)220, (i32)36);
    Stdio.printf("  (a pass later: pop-up %d, segmented %d)\n", pl, sl);
    ck(pl > gPopEmpty + (i32)40, "a pass later the pop-up still shows its title (the screen is checked by the runner's screenshot)");
    ck(gPopNow * (i32)10 >= pl * (i32)8, "the same-turn pop-up picture matches the one a pass later");
    ck(gSegNow * (i32)10 >= sl * (i32)8, "the same-turn segmented picture matches the one a pass later");
    Stdio.printf("READY\n"); // run_ios_snap_tap.sh takes the simulator's screenshot now

    // (b) a press on the native To field through the toolkit, as a test or a replay sends it
    gWin.dispatchMouse(press((u8)UXEventMouseDown, (i32)60, (i32)220));
    gWin.dispatchMouseUp(press((u8)UXEventMouseUp, (i32)60, (i32)220));
    ck(gWin.firstResponder == (UXResponder*)gTo, "a press through the toolkit on a native field makes it the first responder");
    ux_ios_test_call_later((pointer)&afterToolkitPress, (i32)500);
    }

void afterToolkitPress(void)
    {
    ck(gWin.firstResponder == (UXResponder*)gTo, "a pass later the pressed field is still the first responder");
    ck(ux_ios_test_has_focus(gWin.handle, (i32)gTo.index) != (i32)0, "and its native field has the keyboard");
    // a real tap on the Subject field, through UIKit
    ux_ios_post_click(gWin.handle, (i32)60, (i32)280);
    ux_ios_test_call_later((pointer)&afterRealTap, (i32)800);
    }

void afterRealTap(void)
    {
    ck(gWin.firstResponder == (UXResponder*)gSubject, "a real tap on a native field makes it the first responder");
    // a second window over the first, made as an app makes a compose window, and its To field pressed
    UXView* c2 = new UXView();
    gCompose = new UXWindow();
    gCompose.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c2);
    gApp.addWindow(gCompose);
    gCcTo = new UXTextField();
    c2.addSubview(gCcTo, UXGeom.make((i16)20, (i16)100, (i16)260, (i16)40));
    gCompose.tree.finalise();
    gCompose.displayAll();
    ux_ios_test_call_later((pointer)&pressCompose, (i32)800);
    }

void pressCompose(void)
    {
    gCompose.dispatchMouse(press((u8)UXEventMouseDown, (i32)60, (i32)120));
    gCompose.dispatchMouseUp(press((u8)UXEventMouseUp, (i32)60, (i32)120));
    ux_ios_test_call_later((pointer)&afterComposePress, (i32)500);
    }

void afterComposePress(void)
    {
    ck(gCompose.firstResponder == (UXResponder*)gCcTo, "in a second window, a press on its native To field makes it the first responder");
    ck(ux_ios_test_has_focus(gCompose.handle, (i32)gCcTo.index) != (i32)0, "and the second window's native field has the keyboard");
    ux_ios_test_call_later((pointer)&finish, (i32)100);
    }

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS snap-tap\n" : (u8*)"FAIL snap-tap (%d)\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }

void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
