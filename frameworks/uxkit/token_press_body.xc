// token_press_body.xc — the checks of the composite-press test, shared by each backend's wrapper
// (test_ios_token_press.xc, test_appkit_token_press.xc, test_web_token_press.xc).  The wrapper boots
// its driver, makes the application, and provides tpLater, tpNativeFocus
// (whether a view's own control has the platform's keyboard; true where the backend has none) and
// tpQuit, then calls tpStart.  tpLater(step, ms) asks for tpStep to be called after ms (a timer on iOS;
// the desktop and web wrappers run a pass of the run loop and call it at once) with gTpNext set.

i32 gFails = 0;
i32 gTpNext = 0; // the step tpStep runs next (0: none, the test is over)
bool gTpDone = false;
i32 gSw = 0;
i32 gSh = 0;
UXWindow* gMain;
UXWindow* gReader;
UXWindow* gCompose;
UXTokenField* gTo;
UXTextField* gSubject;
UXSearchField* gFind;

void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }

UXEvent* tpPress(UXWindow* w, u8 kind, i32 x, i32 y)
    {
    UXEvent* ev = new UXEvent();
    ev.kind = kind;
    ev.x = (i16)x;
    ev.y = (i16)y;
    ev.handle = w.handle;
    ev.buttons = (u16)1;
    return ev;
    }

// Whether the window's first responder is v or a view inside it (walking up from the responder).
bool tpInside(UXWindow* w, UXView* v)
    {
    UXView* r = (UXView* ?)(Object*)w.firstResponder;
    for (UXView* a = r; a != (UXView*)0; a = a.superview)
        {
        if (a == v)
            {
            return true;
            }
        }
    return false;
    }

void tpClick(UXWindow* w, i32 x, i32 y)
    {
    UXEvent* down = tpPress(w, (u8)UXEventMouseDown, x, y);
    i32 hit = w.hitScrolled(down);
    Stdio.printf("  (press at %d,%d: hit node %d)\n", x, y, hit);
    down = tpPress(w, (u8)UXEventMouseDown, x, y);
    w.dispatchMouse(down);
    w.dispatchMouseUp(tpPress(w, (u8)UXEventMouseUp, x, y));
    }

void tpStart(void)
    {
    UXView* c = new UXView();
    gMain = new UXWindow();
    gMain.open((u8*)"Mail", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c);
    gApp.addWindow(gMain);
    UXTextField* f = new UXTextField();
    c.addSubview(f, UXGeom.make((i16)20, (i16)100, (i16)200, (i16)30));
    gMain.tree.finalise();
    gMain.displayAll();
    tpLater((i32)1, (i32)600);
    }

// A second window, as a phone's reader is, shown for a while.
void tpOpenReader(void)
    {
    UXView* c = new UXView();
    gReader = new UXWindow();
    gReader.open((u8*)"Reader", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c);
    gApp.addWindow(gReader);
    UXTextField* f = new UXTextField();
    c.addSubview(f, UXGeom.make((i16)20, (i16)100, (i16)200, (i16)30));
    gReader.tree.finalise();
    gReader.displayAll();
    tpLater((i32)2, (i32)600);
    }

// The reader closed and a compose window opened in the same turn: a form grid with To (two tokens)
// and Subject, and a search field.
void tpSwap(void)
    {
    gReader.close();
    UXView* c = new UXView();
    gCompose = new UXWindow();
    gCompose.open((u8*)"Compose", UXGeom.make((i16)0, (i16)0, (i16)gSw, (i16)gSh), c);
    gApp.addWindow(gCompose);
    UXFormGrid* grid = new UXFormGrid();
    i32 gw = gSw - (i32)20;
    c.addSubview(grid, UXGeom.make((i16)10, (i16)70, (i16)gw, (i16)200));
    UXLabel* l = new UXLabel();
    grid.addSubview(l, UXGeom.make((i16)0, (i16)6, (i16)50, (i16)20));
    l.setText((u8*)"To:");
    gTo = new UXTokenField();
    i32 tw = gw - (i32)60;
    grid.addSubview(gTo, UXGeom.make((i16)56, (i16)0, (i16)tw, (i16)30));
    gTo.addToken((u8*)"bob@example.net");
    gTo.addToken((u8*)"dave@example.com");
    i32 th = gTo.preferredHeightFor(tw);
    gTo.setFrame(UXGeom.make((i16)56, (i16)0, (i16)tw, (i16)th));
    gTo.relayout();
    gSubject = new UXTextField();
    grid.addSubview(gSubject, UXGeom.make((i16)56, (i16)(th + (i32)8), (i16)tw, (i16)30));
    gFind = new UXSearchField();
    c.addSubview(gFind, UXGeom.make((i16)10, (i16)300, (i16)gw, (i16)30));
    gCompose.tree.finalise();
    gCompose.displayAll();
    tpLater((i32)3, (i32)800);
    }

void tpPressTo(void)
    {
    UXRect tf = gTo.absoluteFrame();
    UXRect ef = gTo.entry.absoluteFrame();
    Stdio.printf("  (To %d,%d %dx%d; its text field %d,%d %dx%d, node %d; chips node %d)\n", (i32)tf.x, (i32)tf.y, (i32)tf.w,
                 (i32)tf.h, (i32)ef.x, (i32)ef.y, (i32)ef.w, (i32)ef.h, (i32)gTo.entry.index, (i32)gTo.chips.index);
    tpClick(gCompose, (i32)tf.x + (i32)tf.w - (i32)20, (i32)tf.y + (i32)tf.h / (i32)2);
    ck(tpInside(gCompose, gTo), "a press past the tokens, at mid-height near the right edge, gives the To field the keyboard");
    ck(gCompose.firstResponder == (UXResponder*)gTo.entry, "the keyboard is in the To field's text field");
    tpLater((i32)4, (i32)500);
    }

void tpAfterTo(void)
    {
    ck(gCompose.firstResponder == (UXResponder*)gTo.entry, "a pass later the To field's text field still has it");
    ck(tpNativeFocus(gCompose, gTo.entry), "and its native field has the platform's keyboard");
    // a press on the first token selects the token: the keyboard goes to the chips
    UXRect tf = gTo.absoluteFrame();
    UXTokenItem* it = (UXTokenItem* ?)gTo.tokens.get((u32)0);
    tpClick(gCompose, (i32)tf.x + (i32)it.x + (i32)10, (i32)tf.y + (i32)it.y + (i32)8);
    ck(gTo.selectedToken() == (i32)0, "a press on a token still selects it");
    ck(gCompose.firstResponder == (UXResponder*)gTo.chips, "and the keyboard is on the tokens");
    // a press past the tokens again lets the token go and gives the text field the keyboard back
    tpClick(gCompose, (i32)tf.x + (i32)tf.w - (i32)20, (i32)tf.y + (i32)tf.h / (i32)2);
    ck(gTo.selectedToken() == (i32)-1, "a press past the tokens lets the selected token go");
    ck(gCompose.firstResponder == (UXResponder*)gTo.entry, "and gives the text field the keyboard back");
    // the search field pressed on its magnifier
    UXRect sf = gFind.absoluteFrame();
    tpClick(gCompose, (i32)sf.x + (i32)6, (i32)sf.y + (i32)sf.h / (i32)2);
    ck(gCompose.firstResponder == (UXResponder*)gFind.entry, "a press on a search field's magnifier gives its text field the keyboard");
    // makeFirstResponder on a composite sends the keyboard to its editing part
    gCompose.makeFirstResponder((UXResponder*)gSubject);
    gCompose.makeFirstResponder((UXResponder*)gTo);
    ck(gCompose.firstResponder == (UXResponder*)gTo.entry, "makeFirstResponder on a token field gives its text field the keyboard");
    tpLater((i32)5, (i32)300);
    }

void tpFinish(void)
    {
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS token-press\n" : (u8*)"FAIL token-press (%d)\n", gFails);
    gTpDone = true;
    tpQuit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }

// The step asked for last (tpLater).
void tpStep(void)
    {
    i32 k = gTpNext;
    gTpNext = (i32)0;
    if (k == (i32)1)
        {
        tpOpenReader();
        }
    else if (k == (i32)2)
        {
        tpSwap();
        }
    else if (k == (i32)3)
        {
        tpPressTo();
        }
    else if (k == (i32)4)
        {
        tpAfterTo();
        }
    else if (k == (i32)5)
        {
        tpFinish();
        }
    }
