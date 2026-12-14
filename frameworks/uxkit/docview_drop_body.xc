// docview_drop_body.xc — dropping on a document in a real window, on every backend (each backend's
// docview test runs it, through the compose body): a table row dragged with a type of the app's own
// and files from the desktop, followed and dropped through the application the way each driver
// reports a drag (UXTableView.noteRowDragBegan, UXApplication.deliverItemHover / deliverItemDrop /
// deliverFileHover / deliverFileDrop) at window points over the document's text.  The drop goes to the
// view under the pointer (UXWindow.dragOver / dragDrop), the document asks its app, shows where it
// would land, and hands over the row's own type, its text, and the text block and byte offset; a drop
// beside the document still reaches the app's own handler.
#import <Stdio.xc>
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDocView.xc"
#import "UXTableView.xc"

i32 gDropFails;
void dropCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gDropFails = gDropFails + (i32)1;
        }
    }
bool dropSame(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && UXPasteboard.streq(a, b);
    }
// A backend's own check that an embedded text block leaves dropped files to its document (AppKit:
// the text view no longer registers for files); 0 where there is none.
callback gDropTakesFiles i32(i32 handle, i32 node);
// Whether this backend's drag step ends at once when no button is held (AppKit, Win32, GTK), so a drag
// out of a view can be followed for a press the test makes up; false where it waits for the pointer.
bool gDropStepEndsUnheld;

class DropScraps : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)2;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return row == (i32)0 ? (u8*)"Budget sheet" : (u8*)"Sales plot";
        }
    Array<String>* rowDragTypes(UXTableView* t, i32 row)
        {
        Array<String>* a = new Array();
        a.add(String.withCString((u8*)"net.example.scrap"));
        return a;
        }
    u8* rowDragData(UXTableView* t, i32 row, u8* type)
        {
        return dropSame(type, (u8*)"net.example.scrap") ? (row == (i32)0 ? (u8*)"scrap-0" : (u8*)"scrap-1") : (u8*)0;
        }
    }

class DropDocApp : Object<UXDocViewDelegate>
    {
    i32 asks;
    i32 drops;
    i32 block;
    i32 caret;
    String* scrap;
    String* text;
    String* file;
    i32 docCanAcceptDrop(UXDocView* v, Array<String>* types)
        {
        asks = asks + (i32)1;
        for (u32 i = (u32)0; i < types.count(); i = i + (u32)1)
            {
            u8* t = types.get(i).cString();
            if (dropSame(t, (u8*)"net.example.scrap") || dropSame(t, (u8*)UX_DRAG_TYPE_FILE_URL))
                {
                return (i32)UX_DRAG_COPY;
                }
            }
        return (i32)UX_DRAG_NONE;
        }
    bool docPerformDrop(UXDocView* v, UXPasteboard* pb, i32 b, i32 c)
        {
        drops = drops + (i32)1;
        block = b;
        caret = c;
        u8* s = pb.stringForType((u8*)"net.example.scrap");
        scrap = s != (u8*)0 ? String.withCString(s) : (String*)0;
        u8* t = pb.stringForType((u8*)UX_DRAG_TYPE_TEXT);
        text = t != (u8*)0 ? String.withCString(t) : (String*)0;
        u8* f = pb.stringForType((u8*)UX_DRAG_TYPE_FILE_URL);
        file = f != (u8*)0 ? String.withCString(f) : (String*)0;
        return true;
        }
    }

// What a view of the app's own drags out (UXView.beginDrag): a scrap's id as a type of the app's own,
// and, if it has one, its name as text.  It counts what it is asked for, so a test sees the data of
// the app's type fetched only on the drop, and how the drag ended.
class DropPictureSource : Object<UXDragSource>
    {
    bool withText;
    i32 scrapAsks;
    i32 ended;
    i32 endedOp;
    Array<String>* dragTypes(void)
        {
        Array<String>* a = new Array();
        a.add(String.withCString((u8*)"net.example.scrap"));
        if (withText)
            {
            a.add(String.withCString((u8*)UX_DRAG_TYPE_TEXT));
            }
        return a;
        }
    u8* dragData(u8* type)
        {
        if (dropSame(type, (u8*)"net.example.scrap"))
            {
            scrapAsks = scrapAsks + (i32)1;
            return (u8*)"scrap-7";
            }
        return withText && dropSame(type, (u8*)UX_DRAG_TYPE_TEXT) ? (u8*)"Quarter chart" : (u8*)0;
        }
    void dragEnded(i32 op)
        {
        ended = ended + (i32)1;
        endedOp = op;
        }
    }
// A view that draws its items itself (a picture per scrap), not a table.
class DropPictureList : UXView
    {
    void drawRect(UXRect r)
        {
        }
    }

String* gDropAppItem;
void dropAppItem(u8* item, i32 window, i32 x, i32 y)
    {
    gDropAppItem = String.withCString(item);
    }

// A drag from a view in one window (a palette of scraps) let go over a document in ANOTHER window of the
// app: it lands in that window's document, at the point under the pointer.  Where the backend can move
// the pointer (testWarpPointer), the window under it is found as a real drag finds it
// (UXViewDriver.pointerWindow); elsewhere the test stands in for the pointer (gUXDragPointerWin).
void dropAcrossWindows(UXApplication* app, UXWindow* from, UXView* pics, DropDocApp* fromApp)
    {
    Stdio.printf("-- a drag from one window dropped on a document in another\n");
    UXView* content2 = new UXView();
    UXWindow* win2 = new UXWindow();
    win2.open((u8*)"Compose", UXGeom.make((i16)460, (i16)0, (i16)420, (i16)360), content2);
    app.addWindow(win2);
    UXDocView* dv2 = new UXDocView();
    content2.addSubview(dv2, UXGeom.make((i16)20, (i16)40, (i16)360, (i16)260));
    dv2.setDoc(UXDoc.fromHTML((u8*)"<p>Hello all, the plan for next week follows.</p>", (UXHTMLViewDelegate*)0), true);
    DropDocApp* da2 = new DropDocApp();
    dv2.delegate = (UXDocViewDelegate*)da2;
    win2.tree.finalise();
    win2.displayAll();
    dv2.relayout();
    win2.displayAll();
    UXTextView* t2 = (UXTextView* ?)dv2.viewOfBlock((u32)0);
    if (t2 == (UXTextView*)0)
        {
        dropCk(false, "a second window with a document");
        win2.close();
        return;
        }
    i32 cx = (i32)0;
    i32 cy = (i32)0;
    i32 ch = (i32)0;
    t2.caretRectAt((i32)6, &cx, &cy, &ch); // after "Hello "
    UXRect ff = t2.frame();
    UXRect a2 = dv2.absoluteFrame();
    i32 lx = (i32)ff.x + cx + (i32)1;
    i32 ly = (i32)ff.y + cy + (ch > (i32)0 ? ch / (i32)2 : (i32)6);
    i32 x2 = (i32)a2.x + lx;
    i32 y2 = (i32)a2.y + ly;
    i32 eb = (i32)-1;
    i32 ec = (i32)-1;
    dv2.insertionPointAt(lx, ly, &eb, &ec);
    bool realPointer = false;
    callback warp i32(i32 handle, i32 x, i32 y) = &gDriver.testWarpPointer;
    callback under i32(i32 * x, i32 * y) = &gDriver.pointerWindow;
    if (warp && under && warp(win2.handle, x2, y2) != (i32)0)
        {
        i32 px = (i32)-1;
        i32 py = (i32)-1;
        i32 h = under(&px, &py);
        Stdio.printf("    (pointer moved into the second window: the driver finds window %d at %d,%d; it is %d at %d,%d)\n",
                     h, px, py, win2.handle, x2, y2);
        if (h != (i32)0)
            {
            dropCk(h == win2.handle && px >= x2 - (i32)2 && px <= x2 + (i32)2 && py >= y2 - (i32)2 && py <= y2 + (i32)2,
                   "the window under the pointer is the second one, at the point it was moved to");
            realPointer = h == win2.handle;
            }
        }
    if (!realPointer)
        {
        Stdio.printf("    (the pointer cannot be placed over a window here: the test stands in for it)\n");
        gUXDragPointerWin = win2.handle;
        gUXDragPointerX = x2;
        gUXDragPointerY = y2;
        }
    DropPictureSource* src = new DropPictureSource();
    src.withText = true;
    i32 d1 = fromApp.drops;
    gUXPressLive = true;
    UXRect pf = pics.absoluteFrame();
    bool ran = pics.beginDrag((UXDragSource*)src, (i32)UX_DRAG_COPY, (UXImage*)0, (i32)pf.x + (i32)10, (i32)pf.y + (i32)10);
    gUXDragPointerWin = (i32)0;
    dropCk(ran && da2.drops == (i32)1 && fromApp.drops == d1, "dragged from the first window, let go over the second: the second window's document took it");
    dropCk(da2.scrap != (String*)0 && dropSame(da2.scrap.cString(), (u8*)"scrap-7"), "...with the view's own type");
    dropCk(da2.text != (String*)0 && dropSame(da2.text.cString(), (u8*)"Quarter chart"), "...and its text");
    dropCk(da2.block == eb && da2.caret == ec, "...at the block and byte under the pointer in that window");
    dropCk(src.ended == (i32)1 && src.endedOp == (i32)UX_DRAG_COPY, "...and the source told the drag ended in a copy");
    win2.close();
    }

i32 dropChecks(UXApplication* app)
    {
    gDropFails = (i32)0;
    Stdio.printf("-- a document as a drop target (rows with a type of their own, files)\n");
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Drop", UXGeom.make((i16)0, (i16)0, (i16)420, (i16)360), content);
    app.addWindow(win);
    UXDocView* dv = new UXDocView();
    content.addSubview(dv, UXGeom.make((i16)20, (i16)40, (i16)360, (i16)260));
    dv.setDoc(UXDoc.fromHTML((u8*)"<p>Dear team, the figures for the quarter are below.</p><p>Regards.</p>", (UXHTMLViewDelegate*)0), true);
    DropDocApp* da = new DropDocApp();
    dv.delegate = (UXDocViewDelegate*)da;
    win.tree.finalise();
    win.displayAll();
    dv.relayout();
    win.displayAll();

    UXTextView* first = (UXTextView* ?)dv.viewOfBlock((u32)0);
    dropCk(first != (UXTextView*)0, "a document of text in a window");
    if (first == (UXTextView*)0)
        {
        win.close();
        return gDropFails;
        }
    if (gDropTakesFiles)
        {
        dropCk(gDropTakesFiles(first.nativeWin, first.nativeNode) == (i32)0, "an embedded text block leaves dropped files to the document (natively)");
        }
    // a point over the first paragraph: where a caret at byte 9 ("the team," -> after "Dear team") is drawn
    i32 cx = (i32)0;
    i32 cy = (i32)0;
    i32 ch = (i32)0;
    first.caretRectAt((i32)9, &cx, &cy, &ch);
    UXRect ff = first.frame();
    UXRect da0 = dv.absoluteFrame();
    i32 lx = (i32)ff.x + cx + (i32)1;
    i32 ly = (i32)ff.y + cy + (ch > (i32)0 ? ch / (i32)2 : (i32)6);
    i32 wx = (i32)da0.x + lx;
    i32 wy = (i32)da0.y + ly;
    i32 eb = (i32)-1;
    i32 ec = (i32)-1;
    dv.insertionPointAt(lx, ly, &eb, &ec);
    Stdio.printf("    (caret 9 drawn at %d,%d h %d in the block; window point %d,%d; there: block %d, byte %d)\n", cx, cy, ch, wx, wy, eb, ec);
    callback hook i32(i32 handle, i32 node, i32 x, i32 y) = &gDriver.textViewIndexAt;
    if (hook && first.isNative())
        {
        dropCk(eb == (i32)0 && ec >= (i32)8 && ec <= (i32)10, "the native text view maps the point back to byte 9 (or a neighbour)");
        }
    else
        {
        dropCk(eb == (i32)0 && ec >= (i32)0, "a point over the first paragraph lands in it");
        }

    DropScraps* scraps = new DropScraps();
    UXTableView* tbl = new UXTableView();
    tbl.dataSource = (UXTableDataSource*)scraps;
    tbl.setDragsRows(true);
    app.setItemDropHandler(&dropAppItem);
    gDropAppItem = (String*)0;

    // a row dragged over the document and dropped there
    tbl.noteRowDragBegan((i32)1); // what each driver does as the drag of a row starts
    app.deliverItemHover((u8*)"Sales plot", win.handle, wx, wy);
    dropCk(da.asks >= (i32)1 && dv.dropShown, "the row over the document: its app asked, a caret line shown");
    dropCk(dv.dropLineY >= (i32)ff.y && dv.dropLineY <= (i32)ff.y + (i32)ff.h, "...at the first paragraph");
    app.deliverItemHover((u8*)"Sales plot", win.handle, (i32)5, (i32)5); // off the document: over the window's margin
    dropCk(!dv.dropShown, "moved off the document: the line goes");
    app.deliverItemHover((u8*)"Sales plot", win.handle, wx, wy);
    app.deliverItemHover((u8*)"Sales plot", win.handle, (i32)-1, (i32)-1);
    app.deliverItemDrop((u8*)"Sales plot", win.handle, wx, wy);
    dropCk(da.drops == (i32)1, "dropped on the document: the document's app took it");
    dropCk(da.scrap != (String*)0 && dropSame(da.scrap.cString(), (u8*)"scrap-1"), "...with the row's own type (its id)");
    dropCk(da.text != (String*)0 && dropSame(da.text.cString(), (u8*)"Sales plot"), "...and its text");
    dropCk(da.block == eb && da.caret == ec, "...at the block and byte under the pointer");
    dropCk(gDropAppItem == (String*)0, "...and not the app's own handler");
    dropCk(!dv.dropShown, "...the caret line gone");

    // a row dropped beside the document: the app's handler, as before
    tbl.noteRowDragBegan((i32)0);
    app.deliverItemDrop((u8*)"Budget sheet", win.handle, (i32)5, (i32)5);
    dropCk(gDropAppItem != (String*)0 && dropSame(gDropAppItem.cString(), (u8*)"Budget sheet") && da.drops == (i32)1,
           "a row dropped beside the document: the app's own item handler");

    // a file dragged in from the desktop and dropped on the document
    app.deliverFileHover(win.handle, wx, wy);
    dropCk(dv.dropShown, "a file over the document: a caret line");
    app.deliverFileDrop((u8*)"/tmp/quarter figures.png", win.handle, wx, wy);
    dropCk(da.drops == (i32)2 && da.file != (String*)0 && dropSame(da.file.cString(), (u8*)"file:///tmp/quarter%20figures.png"),
           "dropped: the document's app gets its file:// URL");
    dropCk(da.block == eb && da.caret == ec && !dv.dropShown, "...at the same place, the line gone");

    // a drag out of a view of the app's own (a picture list, not a table), dropped on the document.  The
    // drag starts at the point over the paragraph, as from mouseDragged once the press has moved; with
    // no real press held, the release is at once, there.
    DropPictureList* pics = new DropPictureList();
    content.addSubview(pics, UXGeom.make((i16)20, (i16)306, (i16)360, (i16)44));
    win.tree.finalise();
    dropCk(UXView.dragThresholdPassed((i32)10, (i32)10, (i32)12, (i32)12) == false
           && UXView.dragThresholdPassed((i32)10, (i32)10, (i32)14, (i32)10), "a move of 2,2 is still a click; 4 is a drag");
    if (gDriver.dragTrackingIsModal() && gDropStepEndsUnheld)
        {
        DropPictureSource* src = new DropPictureSource();
        src.withText = true;
        i32 d0 = da.drops;
        gUXPressLive = true; // as during a real press (the step ends at once: no button is held)
        bool ran = pics.beginDrag((UXDragSource*)src, (i32)UX_DRAG_COPY, (UXImage*)0, wx, wy);
        dropCk(ran && da.drops == d0 + (i32)1, "a view's own drag dropped on the document: the document's app took it");
        dropCk(da.scrap != (String*)0 && dropSame(da.scrap.cString(), (u8*)"scrap-7"), "...with the view's own type (its id)");
        dropCk(da.text != (String*)0 && dropSame(da.text.cString(), (u8*)"Quarter chart"), "...and its text");
        dropCk(da.block == eb && da.caret == ec, "...at the block and byte under the pointer");
        dropCk(src.scrapAsks == (i32)1, "...its own type's data asked for once, for the drop");
        dropCk(src.ended == (i32)1 && src.endedOp == (i32)UX_DRAG_COPY, "...and the source told the drag ended in a copy");
        DropPictureSource* bare = new DropPictureSource();
        bare.withText = false;
        gUXPressLive = true;
        ran = pics.beginDrag((UXDragSource*)bare, (i32)UX_DRAG_COPY, (UXImage*)0, wx, wy);
        dropCk(ran && da.drops == d0 + (i32)2 && da.scrap != (String*)0 && da.text == (String*)0,
               "a drag that offers no text: its own type arrives, and no text is made up");
        DropPictureSource* away = new DropPictureSource();
        away.withText = true;
        gUXPressLive = true;
        ran = pics.beginDrag((UXDragSource*)away, (i32)UX_DRAG_COPY, (UXImage*)0, (i32)5, (i32)5);
        dropCk(ran && da.drops == d0 + (i32)2 && away.ended == (i32)1 && away.endedOp == (i32)UX_DRAG_NONE && away.scrapAsks == (i32)0,
               "let go where no view takes it: nothing dropped, ended with no operation, its data never fetched");
        dropCk(!pics.beginDrag((UXDragSource*)src, (i32)UX_DRAG_COPY, (UXImage*)0, wx, wy),
               "beginDrag with no press held: no drag");
        UXEvent* made = new UXEvent();
        made.x = (i16)wx;
        made.y = (i16)wy;
        dropCk(!pics.dragFromPress((UXDragSource*)src, (i32)UX_DRAG_COPY, (UXImage*)0, made),
               "dragFromPress with a press the app made up: no drag (there is no release to follow)");
        dropAcrossWindows(app, win, pics, da);
        }
    else
        {
        Stdio.printf("    (a view's drag is followed from a real press here: not with a press the test makes up)\n");
        dropCk(!pics.beginDrag((UXDragSource*)new DropPictureSource(), (i32)UX_DRAG_COPY, (UXImage*)0, wx, wy),
               "beginDrag with no press held: no drag (nothing to follow)");
        }

    // the app inserts at the drop point
    dv.moveCaretTo(da.block, da.caret);
    dropCk(first.selectedRange().loc == da.caret && first.selectedRange().len == (i32)0, "moveCaretTo puts the caret at the drop point");
    UXDocPart* np = (UXDocPart*)0;
    if (UXParts.kindFor((u8*)"application/vnd.test.green") != (UXPartKind*)0)
        {
        np = dv.insertPartAtCaretWithSource((u8*)"application/vnd.test.green", Data.withBytes((u8*)"scrap-1", (u32)7));
        dropCk(np != (UXDocPart*)0, "...and a part from the scrap goes in there");
        }
    win.close();
    return gDropFails;
    }
