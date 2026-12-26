// test_appkit_views.xc — on AppKit: a private window is left out of screenshots and shared screens
// (UXWindow.setPrivate, NSWindowSharingNone), a quiet button is borderless (UXButton.setQuiet), and a
// native control is cut to the clipping view it is in.  Run by run_appkit_views.sh.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXWindow.xc"
#import "UXControl.xc"

extern i32 ux_ak_test_hit(i32 handle, i32 x, i32 y);

i32 gFails = 0;
class Presses : Object
    {
    i32 cut;
    void onCut(UXControl* sender)
        {
        cut = cut + (i32)1;
        }
    }
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    d.setInteractive(true); // the platform's own controls, as an app has them
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    ck((u8*)"setPrivate before the window opens: the platform will do it", win.setPrivate(true));
    win.open((u8*)"views", UXGeom.make((i16)80, (i16)80, (i16)360, (i16)240), content);
    UXButton* quiet = new UXButton();
    quiet.setTitle((u8*)"Not now");
    quiet.setQuiet(true);
    content.addSubview(quiet, UXGeom.make((i16)20, (i16)20, (i16)120, (i16)28));
    UXButton* plain = new UXButton();
    plain.setTitle((u8*)"Go on");
    content.addSubview(plain, UXGeom.make((i16)160, (i16)20, (i16)120, (i16)28));
    UXView* panel = new UXView();
    content.addSubview(panel, UXGeom.make((i16)20, (i16)80, (i16)100, (i16)40));
    win.tree.setClipsOf(panel.index, true);
    UXButton* cut = new UXButton();
    cut.setTitle((u8*)"Half");
    Presses* presses = new Presses();
    cut.setAction(&presses.onCut);
    panel.addSubview(cut, UXGeom.make((i16)50, (i16)6, (i16)100, (i16)28));
    UXButton* whole = new UXButton();
    whole.setTitle((u8*)"In");
    panel.addSubview(whole, UXGeom.make((i16)4, (i16)6, (i16)40, (i16)28));
    win.tree.finalise();
    win.displayAll();

    i32 h = win.handle;
    ck((u8*)"...it is left out of pictures of the screen once open", ux_ak_window_test_private(h) == (i32)1);
    bool undone = win.setPrivate(false);
    ck((u8*)"...setPrivate(false) answers false there", !undone);
    Stdio.printf("  (private %d; quiet %d, plain %d)\n", ux_ak_window_test_private(h), ux_ak_test_button_quiet(h, (i32)quiet.index), ux_ak_test_button_quiet(h, (i32)plain.index));
    // macOS keeps a window that was on screen while private out of pictures until it closes: the toolkit
    // says so rather than claim it was undone
    ck((u8*)"...made public again once shown: macOS keeps it private, and setPrivate says so",
       ux_ak_window_test_private(h) == (i32)1 && win.isPrivate());
    ck((u8*)"a quiet button is borderless", ux_ak_test_button_quiet(h, (i32)quiet.index) == (i32)1);
    ck((u8*)"an ordinary one has its border", ux_ak_test_button_quiet(h, (i32)plain.index) == (i32)0);
    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 hh = (i32)0;
    ux_ak_test_control_clip(h, (i32)cut.index, &x, &y, &w, &hh);
    Stdio.printf("  (the cut button's mask: %d,%d %dx%d)\n", x, y, w, hh);
    ck((u8*)"a button half out of its clipping panel is cut at the panel's edge", x == (i32)0 && w == (i32)50 && hh == (i32)28);
    // a press where the panel cuts the button away is not the button's; one on its visible part is
    ck((u8*)"a press on the button's visible part reaches it", ux_ak_test_hit(h, (i32)90, (i32)100) == (i32)cut.index);
    ck((u8*)"a press on its part cut away does not reach it", ux_ak_test_hit(h, (i32)150, (i32)100) != (i32)cut.index);
    UXEvent* pe = new UXEvent();
    pe.kind = (u8)UXEventMouseDown;
    pe.x = (i16)150;
    pe.y = (i16)100;
    win.dispatchMouse(pe); // ...and what the drawn content does with it: the toolkit's hit test too
    ck((u8*)"...nor does the toolkit give it to the button", presses.cut == (i32)0);
    ux_ak_test_control_clip(h, (i32)whole.index, &x, &y, &w, &hh);
    ck((u8*)"one wholly inside it is not cut", w == (i32)-1);
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: private windows, quiet buttons and clipping (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
