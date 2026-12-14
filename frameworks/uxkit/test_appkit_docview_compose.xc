// test_appkit_docview_compose.xc — a compose document as e3mail has it, on AppKit (run_appkit_docview_compose.sh):
//   - the compose checks every backend runs (docview_compose_body.xc): embedded text blocks with no
//     border and no scroller, each as tall as its text; a selected part's ring clipped to the scroll
//     view; a new width laid out at once;
//   - a live resize: the app fits the document to its scroll view in the resize notification, as
//     e3mail does, and at every drawing pass of the drag each text block's native view already has
//     the frame the document laid out for that step's width.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "docview_compose_body.xc"

extern void ux_ak_set_capture(i32 on);
extern i32 ux_ak_test_textview_framed(i32 handle, i32 node);
extern i32 ux_ak_test_textview_takes_files(i32 handle, i32 node);
extern i32 ux_ak_control_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);
extern void ux_ak_test_live_resize(i32 handle, i32 w, i32 h, i32 ms);
extern i32 ux_ak_test_live_done(void);

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
// a find's mark at byte `at` in a native text view: the layout manager's temporary background (orange
// for the current match, yellow for the others), as the compose body's find checks read it
i32 akFindMark(i32 handle, i32 node, i32 at)
    {
    i32 c = ux_ak_test_textview_mark_at(handle, node, at);
    if (c < (i32)0)
        {
        return (i32)0;
        }
    return ((c >> (i32)8) & (i32)255) < (i32)200 ? (i32)2 : (i32)1;
    }
i32 akTakesFiles(i32 handle, i32 node)
    {
    return ux_ak_test_textview_takes_files(handle, node);
    }
i32 akFramed(i32 handle, i32 node)
    {
    return ux_ak_test_textview_framed(handle, node);
    }

UXWindow* gWin;
UXScrollView* gSv;
UXDocView* gDv;
i32 gPasses;  // drawing passes seen during the drag
i32 gBad;     // ...in which a text block's native frame was not the document's
i32 gWidths;  // ...distinct document widths they drew at
i32 gLastW;
i32 gTicks;
i32 gPhase;

// fits the document to its scroll view, as e3mail's compose does in the resize notification
class Follower : Object
    {
    void windowResized(Notification* n)
        {
        i32 w = (i32)gSv.frame().w - (i32)24;
        UXRect d = gDv.frame();
        if ((i32)d.w != w)
            {
            gDv.setFrame(UXGeom.make((i16)4, (i16)4, (i16)w, d.h));
            }
        gSv.setDocumentHeight((i32)gDv.frame().h + (i32)8);
        }
    }

Follower* gFollower; // held here: the notification centre does not keep its observers

// drawn in the window at every pass: the text blocks' native frames against the document's layout
class Probe : UXView
    {
    void drawRect(UXGraphics* g, UXRect d)
        {
        g.fillRectRGB(self.bounds(), (i32)200, (i32)200, (i32)200);
        if (gPhase != (i32)1)
            {
            return;
            }
        gPasses = gPasses + (i32)1;
        // the width the document must have at this pass: the scroll view's (the window's less 40) less 24
        i32 dw = (i32)gWin.contentView.frame().w - (i32)40 - (i32)24;
        if (dw != gLastW)
            {
            gWidths = gWidths + (i32)1;
            gLastW = dw;
            }
        for (u32 i = (u32)0; i < gDv.doc().count(); i = i + (u32)1)
            {
            UXTextView* tv = (UXTextView* ?)gDv.viewOfBlock(i);
            if (tv == (UXTextView*)0)
                {
                continue;
                }
            i32 x = (i32)0;
            i32 y = (i32)0;
            i32 w = (i32)0;
            i32 h = (i32)0;
            ux_ak_control_frame(gWin.handle, (i32)tv.index, &x, &y, &w, &h);
            if (w != dw || (i32)tv.frame().w != dw || h != (i32)tv.frame().h)
                {
                if (gBad < (i32)4)
                    {
                    Stdio.printf("    (pass %d: block %u native %dx%d, laid out %dx%d, for a window %d wide: %d)\n", gPasses, i, w, h,
                                 (i32)tv.frame().w, (i32)tv.frame().h, (i32)gWin.contentView.frame().w, dw);
                    }
                gBad = gBad + (i32)1;
                }
            }
        }
    }

void tick(void)
    {
    gTicks = gTicks + (i32)1;
    if (gPhase == (i32)0 && gTicks == (i32)5)
        {
        gPhase = (i32)1;
        ux_ak_test_live_resize(gWin.handle, (i32)420, (i32)520, (i32)400);
        return;
        }
    if (gPhase == (i32)1 && ux_ak_test_live_done() != (i32)0)
        {
        gPhase = (i32)2;
        Stdio.printf("    (drawing passes in the drag: %d, at %d document widths; with a block out of place: %d; the document now %d wide)\n",
                     gPasses, gWidths, gBad, (i32)gDv.frame().w);
        ck(gWidths >= (i32)2, "the live resize drew the document at more than one width");
        ck(gBad == (i32)0, "...and at every pass each text block, laid out and native, had that pass's width");
        ck((i32)gDv.frame().w == (i32)420 - (i32)40 - (i32)24, "...ending at the scroll view's new width");
        Stdio.printf(gFails == (i32)0 ? "PASS: compose document (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        gApp.stop();
        }
    if (gTicks > (i32)2000)
        {
        Stdio.printf("FAIL: the live resize never finished\n");
        gApp.stop();
        }
    }

class Del : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* a)
        {
        gApp = a;
        gComposeFindMark = &akFindMark;
        gDropTakesFiles = &akTakesFiles;
        gDropStepEndsUnheld = true; // AppKit's step ends at once with no button held
        gFails = gFails + composeChecks(a, &akFramed, true);
        Stdio.printf("-- compose: a live resize\n");
        UXView* content = new UXView();
        gWin = new UXWindow();
        gWin.open((u8*)"Compose", UXGeom.make((i16)120, (i16)120, (i16)560, (i16)520), content);
        a.addWindow(gWin);
        UXView* probe = new Probe();
        content.addSubview(probe, UXGeom.make((i16)0, (i16)0, (i16)560, (i16)10));
        probe.setAutoresizeMask((i32)UX_FLEX_WIDTH);
        gSv = new UXScrollView();
        content.addSubview(gSv, UXGeom.make((i16)20, (i16)20, (i16)520, (i16)480));
        gSv.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
        gDv = new UXDocView();
        gSv.document().addSubview(gDv, UXGeom.make((i16)4, (i16)4, (i16)496, (i16)100));
        gDv.setDoc(UXDoc.fromHTML((u8*)"<p>e3test1 wrote:</p><p>A first paragraph of the reply, long enough to wrap onto more lines as the window narrows, and then some more words to wrap.</p>",
                                  (UXHTMLViewDelegate*)0), true);
        gWin.tree.finalise();
        gWin.displayAll();
        UXTextView* t0 = (UXTextView* ?)gDv.viewOfBlock((u32)0);
        if (t0 != (UXTextView*)0)
            {
            t0.focusAt(true);
            }
        gDv.insertPartAtCaret((u8*)"application/vnd.test.green");
        gSv.setDocumentHeight((i32)gDv.frame().h + (i32)8);
        gWin.tree.finalise();
        gWin.displayAll();
        gFollower = new Follower();
        NotificationCenter.shared().addObserver((Object*)gFollower, &gFollower.windowResized, String.withCString(UXWindowDidResizeNotification), (Object*)gWin);
        a.everyTurn(&tick, (i32)0);
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    d.setInteractive(true); // a real window: the live resize needs one
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    app.setDelegate(new Del());
    app.run();
    if (gPhase != (i32)2)
        {
        Stdio.printf("FAIL: stopped in phase %d\n", gPhase);
        }
    }
