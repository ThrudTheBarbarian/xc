// test_android_views.xc — on the Android emulator: a private window sets FLAG_SECURE on the activity
// (UXWindow.setPrivate), a quiet button is the plain kind (UXButton.setQuiet), a table and a scroll view
// inside a scroll view go into its document and scroll with it, and a native control is cut to the
// clipping view it is in, but not to a native scroll view's own clip view.  Run by run_android_views.sh.
#import <Stdio.xc>
#import "UXAndroidDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXScrollView.xc"
#import "UXTableView.xc"

extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_call_later(pointer fn, i32 ms);
extern i32 ux_and_test_in_scroll_doc(i32 handle, i32 node, i32 scrollNode);
extern void ux_and_test_control_clip(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);

extern void ux_and_test_tap_at(i32 handle, i32 x, i32 y);

i32 gFails = 0;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

class Presses : Object
    {
    i32 cut;
    void onCut(UXControl* sender)
        {
        cut = cut + (i32)1;
        }
    }

class Rows : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"row";
        }
    }

UXWindow* gWin;
UXButton* gQuiet;
UXButton* gPlain;
UXScrollView* gOuter;
UXScrollView* gInner;
UXTableView* gTable;
UXButton* gDeep;
UXButton* gCut;
UXButton* gGone;
Rows* gRows;
Presses* gPresses;

void finish(void)
    {
    ck((u8*)"a press on its visible part does", gPresses.cut == (i32)1);
    Stdio.printf(gFails == (i32)0 ? "PASS: private windows, quiet buttons, nesting and clipping (Android)\n" : "FAIL: %d check(s)\n", gFails);
    ux_and_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void pressed(void)
    {
    ck((u8*)"a press on the button's part cut away does not fire it", gPresses.cut == (i32)0);
    ux_and_test_tap_at(gWin.handle, (i32)90, (i32)130);
    ux_and_test_call_later((pointer)&finish, (i32)500);
    }
void checks(void)
    {
    i32 h = gWin.handle;
    ck((u8*)"setPrivate: the platform does it", gWin.setPrivate(true));
    ck((u8*)"...the activity has FLAG_SECURE", ux_and_test_window_secure() == (i32)1);
    gWin.setPrivate(false);
    ck((u8*)"no private window: no FLAG_SECURE", ux_and_test_window_secure() == (i32)0);

    ck((u8*)"a quiet button has no background (a text button)", ux_and_test_button_quiet(h, (i32)gQuiet.index) == (i32)1);
    ck((u8*)"an ordinary one keeps its background", ux_and_test_button_quiet(h, (i32)gPlain.index) == (i32)0);

    ck((u8*)"a table inside a scroll view is in its document", ux_and_test_in_scroll_doc(h, (i32)gTable.index, (i32)gOuter.index) != (i32)0);
    ck((u8*)"so is a scroll view inside it", ux_and_test_in_scroll_doc(h, (i32)gInner.index, (i32)gOuter.index) != (i32)0);

    i32 x = (i32)0;
    i32 y = (i32)0;
    i32 w = (i32)0;
    i32 hh = (i32)0;
    ux_and_test_control_clip(h, (i32)gCut.index, &x, &y, &w, &hh);
    Stdio.printf("  (the cut button's clip: %d,%d %dx%d px)\n", x, y, w, hh);
    ck((u8*)"a button half out of its clipping panel is cut at the panel's edge", x == (i32)0 && y == (i32)0 && w > (i32)0 && w * (i32)28 - hh * (i32)50 <= (i32)50 && hh * (i32)50 - w * (i32)28 <= (i32)50); // pixels: 50 x 28 at the screen's density, rounded
    // a press where the panel cuts the button away is not the button's; one on its visible part is
    ux_and_test_tap_at(h, (i32)150, (i32)130); // a click is posted after the release: checked in pressed
    ux_and_test_control_clip(h, (i32)gGone.index, &x, &y, &w, &hh);
    ck((u8*)"one wholly outside it is cut away", w == (i32)0 || hh == (i32)0);
    ux_and_test_control_clip(h, (i32)gDeep.index, &x, &y, &w, &hh);
    ck((u8*)"a button far down a scroll view's document is not cut (the platform scrolls it)", w == (i32)-1);

    ux_and_test_call_later((pointer)&pressed, (i32)500);
    }

void testBody(void)
    {
    ux_and_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    UXView* content = new UXView();
    gWin = new UXWindow();
    gWin.open((u8*)"views", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    app.addWindow(gWin);

    gQuiet = new UXButton();
    gQuiet.setTitle((u8*)"Not now");
    gQuiet.setQuiet(true);
    content.addSubview(gQuiet, UXGeom.make((i16)20, (i16)60, (i16)120, (i16)36));
    gPlain = new UXButton();
    gPlain.setTitle((u8*)"Go on");
    content.addSubview(gPlain, UXGeom.make((i16)160, (i16)60, (i16)120, (i16)36));

    // a clipping panel 100 wide: one button half out of it, one wholly out
    UXView* panel = new UXView();
    content.addSubview(panel, UXGeom.make((i16)20, (i16)110, (i16)100, (i16)40));
    gWin.tree.setClipsOf(panel.index, true);
    gCut = new UXButton();
    gCut.setTitle((u8*)"Half");
    gPresses = new Presses();
    gCut.setAction(&gPresses.onCut);
    panel.addSubview(gCut, UXGeom.make((i16)50, (i16)6, (i16)100, (i16)28));
    gGone = new UXButton();
    gGone.setTitle((u8*)"Out");
    panel.addSubview(gGone, UXGeom.make((i16)120, (i16)6, (i16)60, (i16)28));

    gOuter = new UXScrollView();
    content.addSubview(gOuter, UXGeom.make((i16)20, (i16)170, (i16)280, (i16)200));
    UXView* page = new UXView();
    gOuter.document().addSubview(page, UXGeom.make((i16)0, (i16)0, (i16)280, (i16)900));
    gTable = new UXTableView();
    page.addSubview(gTable, UXGeom.make((i16)0, (i16)10, (i16)260, (i16)120));
    gTable.addColumn((u8*)"Name", (i16)200);
    gRows = new Rows();
    gTable.setDataSource(gRows);
    gTable.reloadData();
    gInner = new UXScrollView();
    page.addSubview(gInner, UXGeom.make((i16)0, (i16)150, (i16)260, (i16)100));
    UXView* innerPage = new UXView();
    gInner.document().addSubview(innerPage, UXGeom.make((i16)0, (i16)0, (i16)260, (i16)300));
    gInner.setDocumentHeight((i32)300);
    gDeep = new UXButton();
    gDeep.setTitle((u8*)"Deep");
    page.addSubview(gDeep, UXGeom.make((i16)20, (i16)700, (i16)100, (i16)28));
    gOuter.setDocumentHeight((i32)900);

    gWin.tree.finalise();
    gWin.displayAll();
    ux_and_test_call_later((pointer)&checks, (i32)800);
    }

void main(void)
    {
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
    }
