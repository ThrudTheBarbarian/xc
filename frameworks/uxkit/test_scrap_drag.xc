// test_scrap_drag.xc — dragging typed data out of a table and dropping it on a document, headless:
// a file's path as a file:// URL and back, a drag whose data a source gives only on the drop, a table
// row's own types (UXTableDataSource.rowDragTypes / rowDragData) with its text as the fallback, the
// application's handlers when no view takes a drop, and a document's insertion point and drop
// (UXDocView.insertionPointAt, dropUpdated, dropPerform, moveCaretTo) with drawn text views.  The drop
// routed to the view under the pointer through a real window runs in each backend's test.
#import <Stdio.xc>
#import "UXDragSession.xc"
#import "UXPasteboard.xc"
#import "UXTableView.xc"
#import "UXApplication.xc"
#import "UXDocView.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    return a != (u8*)0 && b != (u8*)0 && UXPasteboard.streq(a, b);
    }

// A source that counts what it is asked for, to show the data is fetched only on the drop.
class CountingSource : Object<UXDragSource>
    {
    i32 asked;
    Array<String>* dragTypes(void)
        {
        Array<String>* t = new Array();
        t.add(String.withCString((u8*)"net.example.scrap"));
        t.add(String.withCString((u8*)UX_DRAG_TYPE_TEXT));
        return t;
        }
    u8* dragData(u8* type)
        {
        asked = asked + (i32)1;
        return same(type, (u8*)"net.example.scrap") ? (u8*)"item-42" : (u8*)"Scrap 42";
        }
    }

// A scrapbook: three rows, each offering its own type with its id.
class Scraps : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)3;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return row == (i32)0 ? (u8*)"Budget" : (row == (i32)1 ? (u8*)"Plot" : (u8*)"Notes");
        }
    Array<String>* rowDragTypes(UXTableView* t, i32 row)
        {
        Array<String>* a = new Array();
        a.add(String.withCString((u8*)"net.example.scrap"));
        return a;
        }
    u8* rowDragData(UXTableView* t, i32 row, u8* type)
        {
        if (same(type, (u8*)"net.example.scrap"))
            {
            return row == (i32)1 ? (u8*)"scrap-1" : (u8*)"scrap-other";
            }
        return (u8*)0;
        }
    }

// A plain table: no types of its own.
class Plain : Object<UXTableDataSource>
    {
    i32 numberOfRows(UXTableView* t)
        {
        return (i32)1;
        }
    u8* valueForCell(UXTableView* t, i32 row, i32 col)
        {
        return (u8*)"just text";
        }
    }

// A document's app: takes drags that offer its type, and files.
class DocApp : Object<UXDocViewDelegate>
    {
    i32 asks;
    i32 drops;
    i32 lastBlock;
    i32 lastCaret;
    String* lastScrap;
    String* lastText;
    String* lastFile;
    i32 docCanAcceptDrop(UXDocView* v, Array<String>* types)
        {
        asks = asks + (i32)1;
        for (u32 i = (u32)0; i < types.count(); i = i + (u32)1)
            {
            u8* t = types.get(i).cString();
            if (same(t, (u8*)"net.example.scrap") || same(t, (u8*)UX_DRAG_TYPE_FILE_URL))
                {
                return (i32)UX_DRAG_COPY;
                }
            }
        return (i32)UX_DRAG_NONE;
        }
    bool docPerformDrop(UXDocView* v, UXPasteboard* pb, i32 block, i32 caret)
        {
        drops = drops + (i32)1;
        lastBlock = block;
        lastCaret = caret;
        u8* s = pb.stringForType((u8*)"net.example.scrap");
        lastScrap = s != (u8*)0 ? String.withCString(s) : (String*)0;
        u8* t = pb.stringForType((u8*)UX_DRAG_TYPE_TEXT);
        lastText = t != (u8*)0 ? String.withCString(t) : (String*)0;
        u8* f = pb.stringForType((u8*)UX_DRAG_TYPE_FILE_URL);
        lastFile = f != (u8*)0 ? String.withCString(f) : (String*)0;
        return true;
        }
    }

String* gAppDropped;
void appDrop(u8* item, i32 window, i32 x, i32 y)
    {
    gAppDropped = String.withCString(item);
    }

void main(void)
    {
    Stdio.printf("-- a file's path as a file:// URL\n");
    u8* u = UXPasteboard.fileURLOf((u8*)"/srv/shared/My Files/a%b#c?.txt");
    ck(same(u, (u8*)"file:///srv/shared/My%20Files/a%25b%23c%3F.txt"), "space, %, # and ? written %XX");
    u8* p = UXPasteboard.pathOfFileURL(u);
    ck(same(p, (u8*)"/srv/shared/My Files/a%b#c?.txt"), "...and read back to the same path");
    UXStr.drop(u);
    UXStr.drop(p);
    u8* w = UXPasteboard.fileURLOf((u8*)"C:\\Docs\\r\u00e9sum\u00e9.pdf");
    ck(same(w, (u8*)"file:///C:/Docs/r%C3%A9sum%C3%A9.pdf"), "a Windows path: forward slashes, UTF-8 bytes %XX");
    u8* wp = UXPasteboard.pathOfFileURL(w);
    ck(same(wp, (u8*)"C:/Docs/r\u00e9sum\u00e9.pdf"), "...read back with its drive first");
    UXStr.drop(w);
    UXStr.drop(wp);
    ck(UXPasteboard.pathOfFileURL((u8*)"https://example.com/x") == (u8*)0, "not a file URL: nil");

    Stdio.printf("-- a drag whose data comes on the drop\n");
    CountingSource* cs = new CountingSource();
    UXDragSession* s = UXDragSession.withSource((UXDragSource*)cs, (i32)UX_DRAG_COPY);
    ck(s.offers((u8*)"net.example.scrap") && s.offers((u8*)UX_DRAG_TYPE_TEXT) && s.types.count() == (u32)2, "its types are known at once");
    ck(cs.asked == (i32)0, "...and no data has been asked for");
    UXPasteboard* pb = s.pasteboardForDrop();
    ck(cs.asked == (i32)2 && same(pb.stringForType((u8*)"net.example.scrap"), (u8*)"item-42") && same(pb.stringForType((u8*)UX_DRAG_TYPE_TEXT), (u8*)"Scrap 42"),
       "on the drop, every type's data, once");
    s.pasteboardForDrop();
    ck(cs.asked == (i32)2, "...and not again");

    Stdio.printf("-- a table row's own types\n");
    UXTableView* tbl = new UXTableView();
    Scraps* src = new Scraps();
    tbl.dataSource = (UXTableDataSource*)src;
    tbl.setDragsRows(true);
    tbl.noteRowDragBegan((i32)1);
    ck(gUXDragSource != (UXDragSource*)0, "a drag of a row begins: the table is the drag's source");
    UXDragSession* rs = UXApplication.rowSession((u8*)"Plot");
    ck(rs.offers((u8*)"net.example.scrap") && rs.offers((u8*)UX_DRAG_TYPE_TEXT), "it offers the row's type and its text");
    UXPasteboard* rpb = rs.pasteboardForDrop();
    ck(same(rpb.stringForType((u8*)"net.example.scrap"), (u8*)"scrap-1"), "the row's data for its type (row 1's id)");
    ck(same(rpb.stringForType((u8*)UX_DRAG_TYPE_TEXT), (u8*)"Plot"), "...and its first column as text");
    ck(UXApplication.rowSession((u8*)"Plot") == rs, "the same drag's next report: the same session");
    ck(UXApplication.rowSession((u8*)"Notes") != rs, "another row's drag (the last one never dropped): a new session");
    UXTableView* plain = new UXTableView();
    Plain* plainSrc = new Plain(); // a table holds its data source weakly: the test keeps it
    plain.dataSource = (UXTableDataSource*)plainSrc;
    plain.setDragsRows(true);
    plain.noteRowDragBegan((i32)0);
    UXDragSession* ps = UXApplication.rowSession((u8*)"just text");
    ck(ps.types.count() == (u32)1 && ps.offers((u8*)UX_DRAG_TYPE_TEXT), "a table with no types of its own: the text alone");
    ck(same(ps.pasteboardForDrop().stringForType((u8*)UX_DRAG_TYPE_TEXT), (u8*)"just text"), "...its first column");

    Stdio.printf("-- no view takes it: the application's handler\n");
    UXApplication* app = new UXApplication();
    gApp = app;
    app.setItemDropHandler(&appDrop);
    tbl.noteRowDragBegan((i32)0);
    app.deliverItemDrop((u8*)"Budget", (i32)999, (i32)10, (i32)10);
    ck(gAppDropped != (String*)0 && same(gAppDropped.cString(), (u8*)"Budget"), "a drop on no window of the app's goes to its item handler, as before");
    ck(gUXDragSource == (UXDragSource*)0 && gUXDragSession == (UXDragSession*)0, "...and the drag is over");

    Stdio.printf("-- a document's insertion point and drop\n");
    UXDocView* dv = new UXDocView();
    dv.setFrame(UXGeom.make((i16)0, (i16)0, (i16)400, (i16)600));
    UXDoc* d = new UXDoc();
    d.addText(AttributedString.withString(String.withCString((u8*)"First paragraph of the message.")));
    d.addText(AttributedString.withString(String.withCString((u8*)"Second one.")));
    dv.setDoc(d, true);
    dv.relayout();
    i32 nText = (i32)0;
    for (u32 i = (u32)0; i < dv.doc().count(); i = i + (u32)1)
        {
        if (dv.doc().blockAt(i).kind == (i32)UX_DOC_TEXT)
            {
            nText = nText + (i32)1;
            }
        }
    ck(nText >= (i32)1, "a document of text, laid out with no window");
    i32 b = (i32)-2;
    i32 c = (i32)-2;
    dv.insertionPointAt((i32)2, (i32)0 - (i32)5, &b, &c);
    ck(b == (i32)0 && c == (i32)0, "above the first line: the start of the first text");
    dv.insertionPointAt((i32)390, (i32)590, &b, &c);
    UXTextView* last = (UXTextView*)dv.viewOfBlock((u32)b);
    ck(b >= (i32)0 && last != (UXTextView*)0 && c == last.length(), "below everything: the end of the last text");
    UXTextView* first = (UXTextView*)dv.viewOfBlock((u32)0);
    UXRect ff = first.frame();
    dv.insertionPointAt((i32)ff.x + (i32)3, (i32)ff.y + (i32)8, &b, &c);
    ck(b == (i32)0 && c >= (i32)0 && c <= (i32)2, "at the start of the first line: offset 0 (or the first character)");
    i32 cx = (i32)0;
    i32 cy = (i32)0;
    i32 ch = (i32)0;
    first.caretRectAt((i32)5, &cx, &cy, &ch);
    dv.insertionPointAt((i32)ff.x + cx, (i32)ff.y + cy + ch / (i32)2, &b, &c);
    ck(b == (i32)0 && c == (i32)5, "at the caret position of byte 5: byte 5 (caretRectAt and indexAtPoint agree)");

    DocApp* da = new DocApp();
    dv.delegate = (UXDocViewDelegate*)da;
    UXDragSession* plainDrag = UXDragSession.begin((Object*)0, new UXPasteboard(), (i32)UX_DRAG_COPY);
    plainDrag.offer((u8*)UX_DRAG_TYPE_TEXT, (u8*)"words");
    ck(dv.dropUpdated(plainDrag, (i32)10, (i32)10) == (i32)UX_DRAG_NONE && da.asks == (i32)1, "a drag of plain text: the app refuses it");
    ck(!dv.dropShown, "...and no caret line");
    tbl.noteRowDragBegan((i32)1);
    UXDragSession* rowDrag = UXApplication.rowSession((u8*)"Plot");
    ck(dv.dropUpdated(rowDrag, (i32)ff.x + cx, (i32)ff.y + cy + ch / (i32)2) == (i32)UX_DRAG_COPY, "a scrap: the app would copy it");
    ck(dv.dropShown && dv.dropLineX == (i32)ff.x + cx && dv.dropLineY == (i32)ff.y + cy, "...a caret line where it would land");
    dv.dropExited(rowDrag);
    ck(!dv.dropShown, "the drag leaves: the line goes");
    ck(dv.dropPerform(rowDrag, (i32)ff.x + cx, (i32)ff.y + cy + ch / (i32)2), "dropped: the app took it");
    ck(da.drops == (i32)1 && da.lastBlock == (i32)0 && da.lastCaret == (i32)5, "...at block 0, byte 5");
    ck(da.lastScrap != (String*)0 && same(da.lastScrap.cString(), (u8*)"scrap-1"), "...with the row's own type");
    ck(da.lastText != (String*)0 && same(da.lastText.cString(), (u8*)"Plot"), "...and its text");
    UXDragSession* fileDrag = UXApplication.fileSession((u8*)"/tmp/picture one.png");
    ck(dv.dropUpdated(fileDrag, (i32)10, (i32)590) == (i32)UX_DRAG_COPY, "a file: the app would take it");
    ck(dv.dropPerform(fileDrag, (i32)10, (i32)590) && da.lastFile != (String*)0 && same(da.lastFile.cString(), (u8*)"file:///tmp/picture%20one.png"),
       "...dropped with its file:// URL");
    dv.moveCaretTo((i32)0, (i32)5);
    ck(first.selectedRange().loc == (i32)5 && first.selectedRange().len == (i32)0, "moveCaretTo: the caret at block 0, byte 5");

    Stdio.printf(gFails == (i32)0 ? "PASS: typed drags and drops on a document\n" : "FAIL: %d check(s)\n", gFails);
    }
