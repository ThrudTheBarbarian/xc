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

String* gDropAppItem;
void dropAppItem(u8* item, i32 window, i32 x, i32 y)
    {
    gDropAppItem = String.withCString(item);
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
