// scripted_drag_body.xc — a test drives whole drags with presses it makes up (UXWindow.scriptDragTo,
// scriptDragHold, scriptDragRelease, dispatchDrag): the press goes through dispatchMouse, and the drag
// that follows it reads the scripted path instead of the platform's pointer.  Each backend's test calls
// scriptedDragChecks in a real window.  Checked: a drawn view that follows its press (trackMouse) gets
// every move and the release; a press held still is a long press (mouseHeld); a press with no path is
// let go at once, as before; an inline toolbar item pressed and let go fires once; a view's own drag
// (dragFromPress) carried to a document is dropped there, with its data.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"
#import "docview_drop_body.xc"

i32 gScriptFails;
void scriptCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gScriptFails = gScriptFails + (i32)1;
        }
    }

// A drawn view that follows its press, as a canvas or a slider does.
class ScriptProbe : UXView
    {
    i32 downs;
    i32 drags;
    i32 ups;
    i32 helds;
    i32 lastX;
    i32 lastY;
    i32 upX;
    i32 hold;
    i32 holdDelay(void)
        {
        return hold;
        }
    void drawRect(UXRect r)
        {
        }
    void mouseDown(UXEvent* e)
        {
        downs = downs + (i32)1;
        self.trackMouse(e);
        }
    void mouseDragged(UXEvent* e)
        {
        drags = drags + (i32)1;
        lastX = (i32)e.x;
        lastY = (i32)e.y;
        }
    void mouseHeld(UXEvent* e)
        {
        helds = helds + (i32)1;
        }
    void mouseUp(UXEvent* e)
        {
        ups = ups + (i32)1;
        upX = (i32)e.x;
        }
    }

// A view of the app's own whose items are dragged out from a press (a scrap list).
class ScriptPics : UXView
    {
    UXDragSource* src;
    i32 started;
    void drawRect(UXRect r)
        {
        }
    void mouseDown(UXEvent* e)
        {
        if (self.dragFromPress(src, (i32)UX_DRAG_COPY, (UXImage*)0, e))
            {
            started = started + (i32)1;
            }
        }
    }

class ScriptTools : Object
    {
    UXToolbar* tb;
    i32 fired;
    i32 lastTag;
    void onTool(UXControl* c)
        {
        fired = fired + (i32)1;
        lastTag = tb.clickedTag();
        }
    }

UXEvent* scriptPress(i32 handle, i32 x, i32 y)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventMouseDown;
    e.handle = handle;
    e.x = (i16)x;
    e.y = (i16)y;
    e.buttons = (u16)UX_BUTTON_LEFT;
    return e;
    }

// stepEndsUnheld: whether this backend's own drag step ends at once when no button is held (AppKit,
// Win32, GTK), so a press with no scripted path can be checked to let go at once; false where the step
// waits for the pointer (the web), which a made-up press must not enter.
i32 scriptedDragChecks(UXApplication* app, bool stepEndsUnheld)
    {
    gScriptFails = (i32)0;
    Stdio.printf("-- whole drags from presses a test makes up (scriptDragTo, dispatchDrag)\n");
    if (gDriver == (UXViewDriver*)0 || !gDriver.dragTrackingIsModal())
        {
        Stdio.printf("    (drags arrive as events on this backend: dispatchMouseDragged / dispatchMouseUp)\n");
        return (i32)0;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Scripted drags", UXGeom.make((i16)0, (i16)0, (i16)440, (i16)460), content);
    app.addWindow(win);
    ScriptProbe* probe = new ScriptProbe();
    content.addSubview(probe, UXGeom.make((i16)20, (i16)20, (i16)200, (i16)100));
    UXToolbar* tb = new UXToolbar();
    ScriptTools* tools = new ScriptTools();
    tools.tb = tb;
    tb.setInline(true);
    tb.allowItem((u8*)"sheet", (u8*)"Spreadsheet", (u8*)"table", (i32)0, (i16)0);
    tb.allowItem((u8*)"chart", (u8*)"Chart", (u8*)"chart", (i32)7, (i16)0);
    tb.setDefaultItems((u8*)"sheet,chart,flex");
    tb.setAction(&tools.onTool);
    content.addSubview(tb, UXGeom.make((i16)240, (i16)20, (i16)180, (i16)26));
    UXDocView* dv = new UXDocView();
    content.addSubview(dv, UXGeom.make((i16)20, (i16)140, (i16)400, (i16)200));
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Dear team, the figures for the quarter are below.</p><p>Regards.</p>", (UXHTMLViewDelegate*)0), true);
    DropDocApp* da = new DropDocApp();
    dv.delegate = (UXDocViewDelegate*)da;
    ScriptPics* pics = new ScriptPics();
    content.addSubview(pics, UXGeom.make((i16)20, (i16)360, (i16)400, (i16)60));
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    win.displayAll();

    UXRect pr = probe.absoluteFrame();
    i32 px = (i32)pr.x + (i32)40;
    i32 py = (i32)pr.y + (i32)30;

    // the path, step by step: every move reaches mouseDragged, then the release mouseUp, all inside the press
    win.scriptDragTo(px + (i32)10, py);
    win.scriptDragTo(px + (i32)30, py + (i32)5);
    win.scriptDragTo(px + (i32)60, py + (i32)12);
    win.scriptDragRelease(px + (i32)70, py + (i32)14);
    win.dispatchMouse(scriptPress(win.handle, px, py));
    scriptCk(probe.downs == (i32)1 && probe.drags == (i32)4, "a scripted press: the view gets its three moves and the move to the release");
    scriptCk(probe.lastX == px + (i32)70 && probe.lastY == py + (i32)14, "...at the points scripted, in the window's terms");
    scriptCk(probe.ups == (i32)1 && probe.upX == px + (i32)70, "...then the release, once, where it was let go");

    // the same in one call
    probe.drags = (i32)0;
    probe.ups = (i32)0;
    win.dispatchDrag(scriptPress(win.handle, px, py), px + (i32)100, py + (i32)40, (i32)5);
    scriptCk(probe.drags == (i32)5 && probe.lastX == px + (i32)100 && probe.lastY == py + (i32)40 && probe.ups == (i32)1,
             "dispatchDrag: five moves in a line to the end, then the release");

    // held still past the view's delay: a long press
    probe.hold = (i32)400;
    probe.drags = (i32)0;
    probe.ups = (i32)0;
    win.scriptDragHold();
    win.scriptDragRelease(px, py);
    win.dispatchMouse(scriptPress(win.handle, px, py));
    scriptCk(probe.helds == (i32)1 && probe.drags == (i32)0 && probe.ups == (i32)1, "a scripted hold: mouseHeld once, then the release");
    probe.hold = (i32)0;

    // a press with no path: let go at once, as before (where the platform's step does not wait)
    if (stepEndsUnheld)
        {
        probe.drags = (i32)0;
        probe.ups = (i32)0;
        win.dispatchMouse(scriptPress(win.handle, px, py));
        scriptCk(probe.drags == (i32)0 && probe.ups == (i32)1, "a press with no scripted path is let go at once, as before");
        }
    // a path that was not used up does not outlive its press
    win.scriptDragTo(px + (i32)5, py);
    win.scriptDragRelease(px + (i32)5, py);
    UXRect tr = tb.absoluteFrame();
    win.dispatchMouse(scriptPress(win.handle, (i32)tr.x + (i32)300, (i32)tr.y - (i32)10)); // on nothing that follows a press
    scriptCk(!uxScriptSet(), "a path the press did not use is cleared with the press");

    // an inline toolbar item: pressed, moved within it, let go there: fires once with its tag
    i32 ix = (i32)tr.x + (i32)12;
    i32 iy = (i32)tr.y + (i32)tr.h / (i32)2;
    win.scriptDragTo(ix + (i32)2, iy);
    win.scriptDragRelease(ix + (i32)2, iy);
    win.dispatchMouse(scriptPress(win.handle, ix, iy));
    scriptCk(tools.fired == (i32)1 && tools.lastTag == (i32)0, "an inline toolbar item pressed and let go on it fires once, with its tag");
    win.scriptDragTo(ix + (i32)200, iy + (i32)80);
    win.scriptDragRelease(ix + (i32)200, iy + (i32)80);
    win.dispatchMouse(scriptPress(win.handle, ix, iy));
    scriptCk(tools.fired == (i32)1, "...dragged off it and let go elsewhere: nothing fires");

    // a view's own drag carried to the document and dropped there
    UXTextView* first = (UXTextView* ?)dv.viewOfBlock((u32)0);
    scriptCk(first != (UXTextView*)0, "a document of text below");
    if (first != (UXTextView*)0)
        {
        UXRect ff = first.frame();
        UXRect dr = dv.absoluteFrame();
        i32 lx = (i32)ff.x + (i32)30;
        i32 ly = (i32)ff.y + (i32)ff.h / (i32)2;
        i32 wx = (i32)dr.x + lx;
        i32 wy = (i32)dr.y + ly;
        i32 eb = (i32)-1;
        i32 ec = (i32)-1;
        dv.insertionPointAt(lx, ly, &eb, &ec);
        DropPictureSource* src = new DropPictureSource();
        src.withText = true;
        pics.src = (UXDragSource*)src;
        UXRect qr = pics.absoluteFrame();
        i32 sx = (i32)qr.x + (i32)20;
        i32 sy = (i32)qr.y + (i32)20;
        win.dispatchDrag(scriptPress(win.handle, sx, sy), wx, wy, (i32)8);
        scriptCk(pics.started == (i32)1, "dragFromPress: the drag starts once the press has moved");
        scriptCk(da.drops == (i32)1, "...carried to the document and let go: the document's app took the drop");
        scriptCk(da.scrap != (String*)0 && dropSame(da.scrap.cString(), (u8*)"scrap-7"), "...with the view's own type (its id)");
        scriptCk(da.text != (String*)0 && dropSame(da.text.cString(), (u8*)"Quarter chart"), "...and its text");
        scriptCk(da.block == eb && da.caret == ec, "...at the block and byte under the release");
        scriptCk(src.ended == (i32)1 && src.endedOp == (i32)UX_DRAG_COPY, "...and the source told it ended in a copy");
        }
    win.close();
    return gScriptFails;
    }
