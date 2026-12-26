// UXTableView.xc — a table, as a datasource and a tree of real GEM objects.
//
// The AppKit split, kept: the table does not hold your data, it ASKS for it.  You
// implement two methods and the table does the rest.
//
//     protocol UXTableDataSource {
//         i32 numberOfRows(UXTableView* t);
//         u8* valueForCell(UXTableView* t, i32 row, i32 col);
//     }
//
// WHAT THIS FILE DOES NOT CONTAIN, and why:
//
//   no scrollbar       the AES owns it.  The table reports its height (contentHeight)
//                      and the window hands that to wind_content_size; gemd then draws a
//                      themed bar, runs the thumb, the wheel and the arrows, narrows the
//                      work area to fit it, and clamps the offset.  See test_scroll.
//
//   no hit-testing     objc_find does it.  Because a scrolled tree really has moved, a
//                      click on a scrolled row lands on that row with no arithmetic.
//
//   no text drawing    a cell IS a G_STRING, so GEM draws it, in the themed font.
//
//   no click routing   a cell does not override mouseDown, so the responder chain carries
//                      the click up to its row, which is what makes the ROW the selectable
//                      thing even though the CELL is what got hit.
//
// What it DOES draw is one filled rectangle, for the selected row — and that is drawn
// because a table row is CONTENT, not chrome.  (A themed "list.row.selected" slice would
// be better still, and would move even this out of Xtg.  There isn't one yet.)
//
// LIFETIME: valueForCell returns a pointer that goes straight into ob_spec, and GEM reads
// it on every draw.  The strings must outlive the table — a literal, or a buffer the
// datasource owns.  Nothing is copied.

#import "AttributedString.xc"
#import "UXString.xc" // UXStr.keep: the strings it is given are its own copies
#import "UXRichText.xc"
#import "UXGem.xc"
#import "UXView.xc"
#import "UXEvent.xc"
#import "IndexSet.xc" // a selection IS an index set — the announcement carries one
#import "UXGraphics.xc"
#import "UXIcon.xc"     // a cell's named icons (iconsForCell)
#import "UXImage.xc"    // ...and the app's own pictures
#import "UXApplication.xc" // gApp — to repaint mid drag-track (the run loop is blocked then)
#import "UXScrollView.xc"  // the table sits in one: it owns the clip/scroll/bar; the table the data
#import "UXDesignable.xc"  // the `outlet` fields below auto-conform to it (the compiler needs it in scope)

// No forward declaration: a protocol may name a class defined later in the file (which is
// how UXApplicationDelegate names UXApplication), and xtc has no `class X;` form.
protocol UXTableDataSource
    {
    i32 numberOfRows(UXTableView * t);
    u8* valueForCell(UXTableView * t, i32 row, i32 col);
    // A row's own height (rows that differ, as a mail list's do); without it every row is rowHeight.
    optional i16 heightOfRow(UXTableView * t, i32 row);
    // A view for a cell, in place of its text: the view fills the cell and draws what the row shows
    // (several lines, glyphs, a dot).  reuse is the view the cell had for its last row, or 0 the first
    // time: give it back filled in for this row, or a new view.  On a native table the view draws into
    // the platform's own cell; a click selects the row.
    optional UXView* viewForCell(UXTableView * t, i32 row, i32 col, UXView * reuse);
    // Styled text for a cell, in place of its plain text: wrapped to the cell's width, as many lines
    // as fit.
    optional AttributedString* attributedValueForCell(UXTableView * t, i32 row, i32 col);
    // The actions a row offers when it is swiped: from the trailing edge (leading false: the user
    // swipes left, as Mail's Archive and Delete) or the leading one (Mark as Read).  0 or empty for
    // none.  The table calls setOnSwipeAction's callback with the action's tag when one is chosen.
    optional Array<UXSwipeAction>* swipeActionsForRow(UXTableView * t, i32 row, bool leading);
    // A row's context menu: shown at the pointer on a secondary click (a long press on iOS and Android),
    // or for the selected row from the keyboard (the menu key, Shift-F10).  0 for none.  Without it, a
    // row with swipe actions shows those as the menu.
    optional UXMenu* menuForRow(UXTableView * t, i32 row);
    // What a row dragged out of the table (setDragsRows) offers besides its text: type identifiers of
    // the app's own ("net.example.item", in reverse-domain form) and standard ones.  Its first column
    // always goes too, as plain text (UX_DRAG_TYPE_TEXT), for receivers that know none of them.  The
    // data of a type is asked for only when the row is dropped (rowDragData), as a string: an id, a
    // path, a serialized value.  Within the app the types arrive on every backend; another app gets
    // the text.
    optional Array<String>* rowDragTypes(UXTableView * t, i32 row);
    optional u8* rowDragData(UXTableView * t, i32 row, u8 * type);
    // A short list of small icons a cell shows after its text (a lamp, a lock, a mark of the app's
    // own), each with the words a screen reader says for it, read with the cell's text.  0 or an empty
    // list for none.  A cell with its own view (viewForCell) shows that instead.
    optional Array<UXCellIcon>* iconsForCell(UXTableView * t, i32 row, i32 col);
    }

// One of a cell's icons (iconsForCell): a UXIcon by name (on macOS and iOS also "sf:<symbol>"
// where the platform draws it) or the app's own picture, 16 pixels square, and its words.
class UXCellIcon : Object
    {
    u8* ownName;  // the copies this object keeps (freed with it)
    u8* ownLabel;
    void dealloc(void)
        {
        UXStr.drop(ownName);
        UXStr.drop(ownLabel);
        }
    u8* name;      // a UXIcon name, or 0 for a picture
    UXImage* image; // the app's picture, or 0 for a named icon
    u8* label;     // what a screen reader says for it ("Lamp lit"); 0 for nothing
    static UXCellIcon* named(u8* name, u8* label)
        {
        UXCellIcon* ic = new UXCellIcon();
        ic.ownName = UXStr.keep(name);
        ic.name = ic.ownName;
        ic.ownLabel = UXStr.keep(label);
        ic.label = ic.ownLabel;
        return ic;
        }
    static UXCellIcon* withImage(UXImage* img, u8* label)
        {
        UXCellIcon* ic = new UXCellIcon();
        ic.image = img;
        ic.ownLabel = UXStr.keep(label);
        ic.label = ic.ownLabel;
        return ic;
        }
    }

#define UX_CELL_ICON 16 // a cell icon's size
#define UX_CELL_ICON_GAP 4

// A cell's text and its icons after it (iconsForCell), drawn as the plain cell draws its text, the
// icons in the text's ink (white on an emphasised selection); read as the text and each icon's words.
class UXIconCellView : UXView
    {
    u8* ownText;
    u8* text;
    Array<UXCellIcon>* icons;
    void dealloc(void)
        {
        UXStr.drop(ownText);
        }
    void setContent(u8* t, Array<UXCellIcon>* list)
        {
        u8* old = ownText;
        ownText = UXStr.keep(t);
        text = ownText;
        UXStr.drop(old);
        icons = list;
        u8* words = UXStr.keep(text != (u8*)0 ? text : (u8*)"");
        for (u32 i = (u32)0; list != (Array<UXCellIcon>*)0 && i < (u32)list.count(); i = i + (u32)1)
            {
            UXCellIcon* ic = (UXCellIcon* ?)list.get(i);
            if (ic != (UXCellIcon*)0 && ic.label != (u8*)0 && ic.label[0] != (u8)0)
                {
                u8* a = UXStr.append(words, words[0] != (u8)0 ? (u8*)", " : (u8*)"");
                u8* b = UXStr.append(a, ic.label);
                UXStr.drop(a);
                UXStr.drop(words);
                words = b;
                }
            }
        self.setAccessibilityLabel(words);
        UXStr.drop(words);
        self.setNeedsDisplay();
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        i32 fh = (i32)b.h - (i32)6;
        if (fh < (i32)13)
            {
            fh = (i32)13;
            }
        bool white = UXTableView.drawingRowEmphasized();
        i32 pen = white ? (i32)0 : (i32)1;
        i32 x = (i32)4;
        if (text != (u8*)0 && text[0] != (u8)0)
            {
            i16 ty = (i16)(((i32)b.h - fh) / (i32)2);
            if (white)
                {
                g.drawTextRGBA(text, (i16)4, ty, (i32)255, (i32)255, (i32)255, (i32)255, fh);
                }
            else
                {
                g.drawText(text, (i16)4, ty, (i32)1, fh);
                }
            i32 tw = gDriver != (UXViewDriver*)0 ? gDriver.textWidth(text, fh) : (i32)0;
            x = (i32)4 + tw + (i32)6;
            }
        i32 y = ((i32)b.h - (i32)UX_CELL_ICON) / (i32)2;
        for (u32 i = (u32)0; icons != (Array<UXCellIcon>*)0 && i < (u32)icons.count(); i = i + (u32)1)
            {
            UXCellIcon* ic = (UXCellIcon* ?)icons.get(i);
            if (ic == (UXCellIcon*)0 || x + (i32)UX_CELL_ICON > (i32)b.w)
                {
                break; // no room: the icons that fit
                }
            if (ic.image != (UXImage*)0 && ic.image.w > (i32)0 && ic.image.h > (i32)0)
                {
                ic.image.drawIn(g, UXGeom.make((i16)0, (i16)0, (i16)ic.image.w, (i16)ic.image.h),
                                UXGeom.make((i16)x, (i16)y, (i16)UX_CELL_ICON, (i16)UX_CELL_ICON), (i32)255);
                }
            else if (ic.name != (u8*)0)
                {
                UXIcon.draw(g, ic.name, x, y, pen);
                }
            x = x + (i32)UX_CELL_ICON + (i32)UX_CELL_ICON_GAP;
            }
        }
    }

// One of a row's swipe actions: its title, its colour (0xRRGGBB), a tag for the app, and whether it
// is destructive (it removes the row: iOS lets a full swipe take it, and draws it red by default).
class UXSwipeAction : Object
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        }
    u8* title;
    i32 rgb;
    i32 tag;
    bool destructive;
    static UXSwipeAction* make(u8* title, i32 rgb, i32 tag)
        {
        UXSwipeAction* a = new UXSwipeAction();
        a.ownTitle = UXStr.keep(title);
        a.title = a.ownTitle;
        a.rgb = rgb;
        a.tag = tag;
        a.destructive = false;
        return a;
        }
    static UXSwipeAction* destructiveAction(u8* title, i32 tag)
        {
        UXSwipeAction* a = UXSwipeAction.make(title, (i32)$FF3B30, tag);
        a.destructive = true;
        return a;
        }
    }

protocol UXTableDelegate
    {
    optional void tableSelectionDidChange(UXTableView * t, i32 row);
    // A key while the table has the keyboard (a letter, Delete, Return, an arrow; not one with Command on
    // Apple's platforms or Control elsewhere): true when the app took it.  A key the app does not take goes
    // to the table's keyDown (a subclass's), then to the platform's own handling: arrows, type-select.
    optional bool tableKey(UXTableView * t, UXEvent * e);
    }

// The type of that optional method, so it can be taken as a `callback` and tested.
// A column: a title and a width.  Nothing else — the table lays cells out from these.
class UXTableColumn : Object
    {
    u8* ownTitle; // the copy of title this object keeps (freed with it)
    void dealloc(void)
        {
        UXStr.drop(ownTitle);
        }
    u8* title;
    i16 width;
    void init(void)
        {
        title = "";
        width = (i16)80;
        }
    }

    // A cell.  A G_STRING, so GEM draws the text and we write nothing.  It deliberately does
    // NOT override mouseDown: the click bubbles up the responder chain to the row.
    // A cell.  Custom-drawn (UXKindView) so the backends that paint the table themselves (GEM) control
    // the font size + vertical centring — the AES's stock G_STRING is a fixed 14px, which reads small in
    // a list.  Win32/AppKit render the table natively and never draw this.
#define UX_CELL_PLAIN 0
#define UX_CELL_GROUP 1 // a source list's group heading: small, bold, grey
#define UX_CELL_TEXT 13 // a styled cell's text size

    class UXTableCell : UXView
    {
    u8* text;
    i32 style;             // UX_CELL_*
    UXView* custom;        // the data source's view for this cell, filling it (viewForCell)
    AttributedString* rich; // styled text in place of text (attributedValueForCell)
    void init(void)
        {
        super.init();
        text = (u8*)0;
        style = (i32)UX_CELL_PLAIN;
        custom = (UXView*)0;
        rich = (AttributedString*)0;
        }
    // The cell shows v (0: none), filling it; a different view replaces the last.
    void setCustom(UXView* v)
        {
        if (v == custom)
            {
            if (v != (UXView*)0)
                {
                owner.setFrameOf(v.index, UXGeom.make((i16)0, (i16)0, self.frame().w, self.frame().h));
                v.setNeedsDisplay();
                }
            return;
            }
        if (custom != (UXView*)0)
            {
            custom.removeFromSuperview();
            }
        custom = v;
        if (v != (UXView*)0)
            {
            self.addSubview(v, UXGeom.make((i16)0, (i16)0, self.frame().w, self.frame().h));
            }
        }
    UXKind kind(void)
        {
        return UXKindView;
        }

    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (custom != (UXView*)0)
            {
            return; // the view draws the cell
            }
        if (rich != (AttributedString*)0)
            {
            UXRect b = self.bounds();
            UXRichText.draw(g, rich, UXGeom.make((i16)4, (i16)2, (i16)(b.w - (i16)8), (i16)(b.h - (i16)4)), (i32)UX_CELL_TEXT, (i32)0);
            return;
            }
        if (text == (u8*)0)
            {
            return;
            }
        i16 fh = (i16)(self.bounds().h - (i16)6); // font scales with the row (a roomy cell)
        // ...but never smaller than the AES's stock
        if (fh < (i16)13)
            {
            fh = (i16)13;
            }
        if (style == (i32)UX_CELL_GROUP)
            {
            g.drawTextFontRGBA(text, (i16)4, (i16)((self.bounds().h - (i16)11) / (i16)2), (u8*)0, (i32)11, (i32)700, false,
                               (i32)128, (i32)128, (i32)132, (i32)255);
            return;
            }
        i16 ty = (i16)((self.bounds().h - fh) / (i16)2); // vertically centred in the row
        g.drawText(text, (i16)4, ty, (i32)1, (i32)fh);
        }
    }

    // A row.  A G_USERDEF, because the one thing GEM will not draw for us is the selection
    // highlight (no object type honours OS_SELECTED with a background fill).
// The row a cell's own view (viewForCell) is being drawn in: whether it is selected, and whether the
// selection is emphasised (the platform's strong highlight: the key window's focused list, where text
// goes white on the accent colour; otherwise a pale highlight with the usual text).  Set just before the
// cell is drawn, so a view's drawRect reads it through UXTableView.drawingRowSelected / ...Emphasized.
bool gUXCellRowSelected;
bool gUXCellRowEmphasized;

    class UXTableRow : UXView
    {
    weak : UXTableView* table; // weak: the table owns the tree that owns us
    i32 row;

    void init(void)
        {
        super.init();
        table = (UXTableView*)0;
        row = (i32)0;
        }
    UXKind kind(void)
        {
        return UXKindView;
        }

    // The selected background — the whole of this class's drawing.  The cells are
    // G_STRINGs and GEM draws them on top of this, because draw_rec paints an object
    // before it recurses into that object's children.  Pen 8 is light grey, so the
    // cells' black text stays readable on it without our touching the text at all.
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (table != (UXTableView*)0)
            {
            table.drawCount = table.drawCount + (i32)1;
            }
        // the row's cells (and their own views) are drawn after it: they read its state
        gUXCellRowSelected = self.isSelected();
        gUXCellRowEmphasized = false; // the drawn selection is the pale one: text stays as it is
        if (!self.isSelected())
            {
            return;
            }
        g.fillRect(self.bounds(), (i32)UX_PEN_SELECT); // bounds: UXGraphics converts
        }

    bool isSelected(void)
        {
        return owner.selectedOf(index);
        }

    // A click selects the row.  With multi-select on, the modifiers decide (as every list does):
    // ctrl toggles this row into/out of the set, shift extends from the anchor, a plain click
    // replaces.  AppKit's native NSTableView does this itself and never routes through here.
    void mouseDown(UXEvent* e)
        {
        if (table == (UXTableView*)0)
            {
            return;
            }
        table.takeKeyboard(); // a click on a row gives the table the keys, as on every platform's list
        // Modifier clicks are discrete (no drag): ctrl toggles this row, shift extends from the anchor.
        if (table.allowsMultipleSelection() && (e.modifiers & gUXCommandModifier) != (u16)0)
            {
            table.toggleRow(row);
            return;
            }
        if (table.allowsMultipleSelection() && (e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0)
            {
            table.extendSelectionTo(row);
            return;
            }
        // A plain press selects this row (the anchor), then tracks a drag to sweep a range/selection
        // -- or, on a row that can be dragged out, a drag of the row to wherever it is let go.
        i32 r = row; // what the selection sets off may bring another row into this object
        table.selectRow(r);
        if (table.rowDragText(r) != (u8*)0)
            {
            table.trackRowDrag(r, (i32)e.x, (i32)e.y);
            return;
            }
        table.beginDragSelect();
        }
    // The secondary button drags a row too, where the row can be dragged out; else it shows the row's
    // context menu.
    void rightMouseDown(UXEvent* e)
        {
        i32 r = row;
        if (table != (UXTableView*)0 && table.rowDragText(r) != (u8*)0)
            {
            table.selectRow(r);
            table.trackRowDrag(r, (i32)e.x, (i32)e.y);
            return;
            }
        if (table != (UXTableView*)0 && table.showRowMenu(r, (i32)e.x, (i32)e.y))
            {
            return;
            }
        super.rightMouseDown(e);
        }
    }

    // The column-title header, drawn ABOVE the rows on the backends that paint the table themselves
    // (GEM; Win32/AppKit use their native header instead and hide this subtree).  It draws the titles at
    // each column's x with a rule beneath — the same data the rows read.
    class UXTableHeader : UXView
    {
    weak : UXTableView* table;
    void init(void)
        {
        super.init();
        table = (UXTableView*)0;
        }
    UXKind kind(void)
        {
        return UXKindView;
        }
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        if (table == (UXTableView*)0)
            {
            return;
            }
        UXRect b = self.bounds();
        g.fillRect(b, (i32)9); // darker grey: a header strip that
                               // reads as chrome, not the pen-8 window
        i32 ncol = table.numberOfColumns();
        i16 cx = (i16)4;
        i16 fh = (i16)(b.h - (i16)6);
        if (fh < (i16)13)
            {
            fh = (i16)13;
            }
        i16 ty = (i16)((b.h - fh) / (i16)2);
        for (i32 c = (i32)0; c < ncol; c = c + (i32)1)
            {
            g.drawText(table.columnTitle(c), cx, ty, (i32)1, (i32)fh); // black title, matches cells
            cx = (i16)(cx + table.columnWidth(c));
            }
        g.drawLine((i16)0, (i16)(b.h - (i16)1), b.w, (i16)(b.h - (i16)1), (i32)1); // rule under the header
        }
    }

    // The drawn table's swipe actions: buttons in their colours over the end of the swiped row.
#define UX_SWIPE_W 74
#define UX_TABLE_ROWS 48       // row objects a table keeps, unless more show at once
#define UX_TABLE_ROWS_MOST 512
    class UXSwipeStrip : UXView
    {
    weak : UXTableView* table;
    i32 row;
    bool leading;
    Array<UXSwipeAction>* actions;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        for (u32 k = (u32)0; k < actions.count(); k = k + (u32)1)
            {
            UXSwipeAction* a = (UXSwipeAction* ?)actions.get(k);
            i32 x = (i32)k * (i32)UX_SWIPE_W;
            g.fillRectRGB(UXGeom.make((i16)x, (i16)0, (i16)UX_SWIPE_W, b.h), (a.rgb >> (i32)16) & (i32)255, (a.rgb >> (i32)8) & (i32)255,
                          a.rgb & (i32)255);
            i32 tw = UXTextLayout.spanWidth(a.title, (i32)0, UXSwipeStrip.len(a.title), (i32)12);
            g.drawTextFontRGBA(a.title, (i16)(x + ((i32)UX_SWIPE_W - tw) / (i32)2), (i16)((i32)b.h / (i32)2 - (i32)7), (u8*)"", (i32)12,
                               (i32)UXWEIGHT_SEMIBOLD, false, (i32)255, (i32)255, (i32)255, (i32)255);
            }
        }
    void mouseDown(UXEvent* e)
        {
        UXRect a = self.absoluteFrame();
        i32 k = ((i32)e.x - (i32)a.x) / (i32)UX_SWIPE_W;
        if (table != (UXTableView*)0)
            {
            table.chooseSwipeAction(row, leading, k);
            }
        }
    static i32 len(u8* s)
        {
        i32 n = (i32)0;
        while (s[n] != (u8)0)
            {
            n = n + (i32)1;
            }
        return n;
        }
    }

    // The drawn table's refresh strip: shown over the top of the rows while the table refreshes.
    class UXRefreshStrip : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        UXRect b = self.bounds();
        g.fillRectRGB(b, (i32)236, (i32)236, (i32)238);
        g.drawTextFontRGBA((u8*)"Refreshing...", (i16)((i32)b.w / (i32)2 - (i32)36), (i16)((i32)b.h / (i32)2 - (i32)6), (u8*)"",
                           (i32)12, (i32)UXWEIGHT_NORMAL, false, (i32)110, (i32)110, (i32)115, (i32)255);
        }
    }

    class UXTableView : UXView
    {
    // `outlet`: a connection in the document binds the table to a controller by name (the
    // datasource, the delegate), through the compiler's generated setOutlet.
    weak : outlet UXTableDataSource* dataSource;
    weak : outlet UXTableDelegate* delegate;

    Array<UXTableColumn>* columns; // UXTableColumn
    // UXTableRow: as many as show and a few more, however long the list is.  Row r is in rows[r mod count]
    // (rowView fills it when it holds another row).  A window's tree never gives a place back and has 16 bits
    // for them, so a row object per row of data used it up: 2,000 messages, 4,000 places.
    Array<UXTableRow>* rows;
    IndexSet* picked;              // the selected rows: a row object only shows it
    // Counts the reloads.  A press, a drag or a swipe that began before one meant a row by its number: after
    // it that number may be another row's, so it ends without doing anything.
    i32 reloads;
    i32 swipeAsked;                // the count when a native list last asked for a row's swipe actions
    i32 minRowH;                   // the lowest row's height, for how many can show
    UXTableHeader* header;         // the column-title strip (GEM/Win32-box path; native tables ignore it)
    UXScrollView* scroll;          // the scroller the table sits in: header pinned, rows in its document (GEM
                                   // path).  It owns clipping + the bar + wheel/arrows/thumb; the table the data.
    bool nativeReload;             // rows changed since the native control was last filled
    bool nativeSelDirty;           // the MODEL's selection moved (replay, app code): push it to the control
    i16 headerH;                   // its height; rows start below it
    bool showsHeader;              // false: no title strip (a source list)
    bool alternatingRows;          // stripes on every other row, where the platform draws them (AppKit)
    i16 rowHeight;
    bool rowHeightSet; // the app chose it (setRowHeight): a native table takes it too
    i32 selectedRow;     // the anchor row: -1 = none, else the last row clicked (shift extends from it)
    i32 lastMenuRow;     // the row whose context menu was shown last (-1 none): for an item's action
    bool inNativeKey;    // nativeKey is offering a key to keyDown
    bool nativeKeyDeclined; // ...and keyDown let it through (the platform handles it)
    i32 nativeScrollRow; // scrollRowToVisible asked for this row (-1 none): the driver brings it into view
    Array<UXSwipeAction>* swipeHeld; // the swipe actions swipeActionAt read last (their titles live on)
    bool allowsMultiple; // off: one row at a time; on: ctrl toggles, shift extends a range
    bool dragsRows;      // a row can be dragged out, onto a window of the app (UXApplication.setItemDropHandler)
    i32 nrows;
    i32* rowTops;   // with heightOfRow: each row's top in the document, and the total at [nrows]
    i32 rowTopsCap;
    callback onRefresh void(UXTableView* sender); // pull to refresh (setOnRefresh)
    callback onSwipeAction void(UXTableView* sender, i32 row, i32 tag); // a row's swipe action chosen
    UXSwipeStrip* swipeStrip;                     // the drawn table's revealed actions
    bool refreshing;
    UXRefreshStrip* refreshStrip; // the drawn table's indicator
    i32 refreshWin;               // where the native table lives, for its spinner
    i32 refreshNode;

    // How many rows the AES actually called back into.  This is the scaling number: a row
    // that is scrolled out of sight is pruned by OF_CLIPCHILDREN *before* draw_obj runs, so
    // it is never visited at all, and neither are its cells.  One i32 buys the ability to
    // MEASURE that instead of believing it — see test_table.
    i32 drawCount;

    // How many row objects EXIST.  The surplus over nrows is hidden, not deleted.
    i32 builtRows;

    void init(void)
        {
        super.init();
        dataSource = (UXTableDataSource*)0;
        delegate = (UXTableDelegate*)0;
        columns = new Array();
        rows = new Array();
        picked = new IndexSet();
        reloads = (i32)0;
        swipeAsked = (i32)0;
        minRowH = (i32)0;
        header = (UXTableHeader*)0;
        scroll = (UXScrollView*)0;
        nativeReload = false;
        nativeSelDirty = false;
        headerH = (i16)20;
        showsHeader = true;
        alternatingRows = true;
        rowHeight = (i16)16;
        selectedRow = (i32)-1;
        allowsMultiple = false;
        dragsRows = false;
        nrows = (i32)0;
        lastMenuRow = (i32)-1;
        nativeScrollRow = (i32)-1;
        rowTops = (i32*)0;
        rowTopsCap = (i32)0;
        onRefresh = (callback void(UXTableView * sender))0;
        onSwipeAction = (callback void(UXTableView * sender, i32 row, i32 tag))0;
        swipeStrip = (UXSwipeStrip*)0;
        refreshing = false;
        refreshStrip = (UXRefreshStrip*)0;
        refreshWin = (i32)-1;
        refreshNode = (i32)-1;
        drawCount = (i32)0;
        builtRows = (i32)0;
        }

    // UXKindTable: GEM/Win32 paint it as a box and draw the row/cell subtree (below); AppKit
    // overlays a native NSTableView driven straight from this object (see attachTo's peer).
    UXKind kind(void)
        {
        return UXKindTable;
        }

    // Hand this object to the driver as the node's peer.  A backend that overlays a native table
    // (AppKit) reads rows/columns/selection from it; GEM/Win32 ignore it (no-op) and render the
    // subtree.  Set after super.attachTo, so `index`/`owner` are live.
    void attachTo(UXViewTree* t, UXRect frame)
        {
        super.attachTo(t, frame);
        t.setPeerOf(index, (pointer)self);
        t.setClipsOf(index, true);
        // The scroller fills the table and does all the scrolling (clip + bar + wheel/arrows/thumb).
        // On AppKit/win32 the native table overlays this whole subtree, so it only shows on GEM.
        scroll = new UXScrollView();
        self.addSubview(scroll, UXGeom.make((i16)0, (i16)0, frame.w, frame.h));
        scroll.setAutoresizeMask((i32)UX_FLEX_WIDTH | (i32)UX_FLEX_HEIGHT);
        scroll.setLineHeight(rowHeight);
        scroll.onMoved = &self.placeRows;
        }

    // ---- native-overlay bridge (a driver's NSTableView datasource reads these) -------
    // A native table pulls the same data the GEM subtree does — row count and cell strings from the
    // datasource, titles/widths from the columns — so one datasource drives every backend.
    i32 nativeRowCount(void)
        {
        return self.countRows();
        }
    u8* nativeCellText(i32 row, i32 col)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return (u8*)"";
            }
        return dataSource.valueForCell(self, row, col);
        }
    u8* columnTitle(i32 c)
        {
        if (c < (i32)0 || c >= (i32)columns.count())
            {
            return (u8*)"";
            }
        return ((UXTableColumn* ?)columns.get((u32)c)).title;
        }
    i16 columnWidth(i32 c)
        {
        if (c < (i32)0 || c >= (i32)columns.count())
            {
            return (i16)80;
            }
        return ((UXTableColumn* ?)columns.get((u32)c)).width;
        }
    // Let a row be dragged out of the table and dropped on one of the app's windows: the drop
    // hands the app the row's first column (UXApplication.setItemDropHandler).  Where the backend
    // supports it (AppKit).
    void setDragsRows(bool on)
        {
        dragsRows = on;
        }
    i32 nativeDragsRows(void)
        {
        return dragsRows ? (i32)1 : (i32)0;
        }
    // What row `row` carries when it is dragged out, or 0 when it is not dragged: its first column,
    // if the table drags its rows.  An outline answers from its source.
    u8* rowDragText(i32 row)
        {
        return dragsRows ? self.nativeCellText(row, (i32)0) : (u8*)0;
        }
    // Whether a row's drag reports where it began (an outline's does, so a line can start at the row).
    bool reportsDragStart(void)
        {
        return false;
        }
    // A drag of row `row` begins, on any backend (the toolkit's own tracking, or the platform's native
    // table starting one): what it offers comes from this table from here on.  The drivers call it as a
    // native drag starts.
    void noteRowDragBegan(i32 row)
        {
        UXTableRowDrag* d = new UXTableRowDrag();
        d.table = self;
        d.row = row;
        d.reloads = reloads;
        uxBeginRowDrag((UXDragSource*)d);
        }
    // A row dragged out of the table as the toolkit draws it (the backends without a native table):
    // the pointer is followed until it is let go, each step reported to the application as a hover
    // and the release as a drop, in the window's terms.  A press that does not move is a click.
    void trackRowDrag(i32 row, i32 x0, i32 y0)
        {
        u8* text = self.rowDragText(row);
        if (text == (u8*)0 || owner == (UXViewTree*)0 || gApp == (UXApplication*)0 || !gDriver.dragTrackingIsModal())
            {
            return;
            }
        UXTableRowDrag* d = new UXTableRowDrag();
        d.table = self;
        d.row = row;
        d.reloads = reloads;
        i32 op = (i32)UX_DRAG_NONE;
        UXApplication.followItemDrag((UXDragSource*)d, (i32)UX_DRAG_COPY | (i32)UX_DRAG_MOVE, text, owner.winHandle,
                                     x0, y0, true, self.reportsDragStart(), &op);
        }
    i32 nativeAllowsMultiple(void)
        {
        return allowsMultiple ? (i32)1 : (i32)0;
        }
    // A native backend asks this to choose a native TREE control over a flat list.  A plain table is
    // not an outline; UXOutlineView overrides it and answers the item hooks below.
    i32 nativeIsOutline(void)
        {
        return (i32)0;
        }
    // The mobile native tables show an outline as its flattened rows, each indented by its depth
    // with a disclosure control (UITableView / ListView have no tree of their own).  A plain table's
    // rows are all at depth 0 with nothing to disclose; UXOutlineView answers for real.
    i32 nativeRowLevel(i32 r)
        {
        return (i32)0;
        }
    // bit 0: the row can open; bit 1: it is open
    i32 nativeRowDisclosure(i32 r)
        {
        return (i32)0;
        }
    void nativeToggleRow(i32 r)
        {
        }

    void setDataSource(UXTableDataSource* d)
        {
        dataSource = d;
        self.loadIfShown();
        }
    // A source set on a table already in a window, with its columns, shows its rows at once, as a
    // native table that pulls them does: the drawn table builds its rows only in reloadData.
    void loadIfShown(void)
        {
        if (scroll != (UXScrollView*)0 && columns.count() > (u16)0 && self.hasSource())
            {
            self.reloadData();
            }
        }
    bool hasSource(void)
        {
        return dataSource != (UXTableDataSource*)0;
        }
    void setDelegate(UXTableDelegate* d)
        {
        delegate = d;
        }
    void setRowHeight(i16 h)
        {
        rowHeight = h;
        rowHeightSet = true;
        // rows already made are filled and laid out again at the new height
        if (rows.count() > (u16)0 && owner != (UXViewTree*)0)
            {
            self.computeRowTops();
            self.refillRows();
            }
        self.setNeedsDisplay();
        }
    i16 rowHeightValue(void)
        {
        return rowHeight;
        }
    i32 numberOfColumns(void)
        {
        return (i32)columns.count();
        }
    i32 rowCount(void)
        {
        return nrows;
        }
    i32 selection(void)
        {
        return selectedRow;
        }

    // ---- multi-selection ------------------------------------------------------
    // Selection state lives in each row object (OS_SELECTED), so the set is however many rows carry
    // it — no separate list to keep in step.  allowsMultiple only gates how a click builds it.
    // A native list (AppKit, iOS, Win32, GTK, Android) follows it on the next display, whenever it is set.
    void setAllowsMultipleSelection(bool on)
        {
        if (allowsMultiple != on)
            {
            allowsMultiple = on;
            self.setNeedsDisplay();
            }
        }
    bool allowsMultipleSelection(void)
        {
        return allowsMultiple;
        }

    bool isRowSelected(i32 r)
        {
        if (r < (i32)0 || r >= nrows)
            {
            return false;
            }
        return picked.containsIndex(r);
        }
    i32 selectedCount(void)
        {
        return (i32)picked.count();
        }
    // Fill out[0..max) with the selected row indices (ascending); return how many there are.
    i32 selectedRows(i32* out, i32 max)
        {
        i32 n = (i32)0;
        for (i32 r = (i32)0; r < nrows; r++)
            {
            if (self.isRowSelected(r))
                {
                if (n < max)
                    {
                    out[n] = r;
                    }
                n = n + (i32)1;
                }
            }
        return n;
        }

    void addColumn(u8* title, i16 width)
        {
        UXTableColumn* c = new UXTableColumn();
        c.ownTitle = UXStr.keep(title);
        c.title = c.ownTitle;
        c.width = width;
        columns.add(c);
        self.setNeedsDisplay();
        }

    // How tall the table really is.  The window hands this to setContentSize, and the
    // AES turns it into a scrollbar.  (The table cannot reach the window itself — an
    // UXView -> UXWindow import would be a cycle — so the app wires the two together.)
    i16 contentHeight(void)
        {
        return (i16)self.documentHeight();
        }

    // ---- swipe actions ------------------------------------------------------------------------
    // Hear a row's swipe action chosen: the row, and the action's tag (UXTableDataSource.swipeActionsForRow).
    void setOnSwipeAction(callback c void(UXTableView* sender, i32 row, i32 tag))
        {
        onSwipeAction = c;
        }
    Array<UXSwipeAction>* swipeActions(i32 row, bool leading)
        {
        if (dataSource == (UXTableDataSource*)0 || row < (i32)0 || row >= nrows)
            {
            return (Array<UXSwipeAction>*)0;
            }
        callback f Array<UXSwipeAction>*(UXTableView * t, i32 r, bool l) = &dataSource.swipeActionsForRow;
        return f ? f(self, row, leading) : (Array<UXSwipeAction>*)0;
        }
    // The k-th of a row's swipe actions.  The array the data source made is kept until the next call, so
    // a title handed to the driver (nativeSwipeTitle) lives while the driver copies it: the action owns
    // its title's copy and frees it with itself.
    UXSwipeAction* swipeActionAt(i32 row, bool leading, i32 k)
        {
        Array<UXSwipeAction>* a = self.swipeActions(row, leading);
        swipeHeld = a;
        if (a == (Array<UXSwipeAction>*)0 || k < (i32)0 || k >= (i32)a.count())
            {
            return (UXSwipeAction*)0;
            }
        return (UXSwipeAction* ?)a.get((u32)k);
        }
    // An action was chosen (by the native table's swipe, the drawn strip, or the app): the app hears it.
    void chooseSwipeAction(i32 row, bool leading, i32 k)
        {
        UXSwipeAction* a = self.swipeActionAt(row, leading, k);
        self.hideSwipeActions();
        if (a != (UXSwipeAction*)0 && onSwipeAction != (callback void(UXTableView * sender, i32 row, i32 tag))0) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            onSwipeAction(self, row, a.tag);
            }
        }
    // For a driver: how many actions an edge of a row has, one's title, colour and style (bit 0
    // destructive), and choosing one.
    i32 nativeSwipeCount(i32 row, i32 leading)
        {
        swipeAsked = reloads;
        Array<UXSwipeAction>* a = self.swipeActions(row, leading != (i32)0);
        return a == (Array<UXSwipeAction>*)0 ? (i32)0 : (i32)a.count();
        }
    u8* nativeSwipeTitle(i32 row, i32 leading, i32 k)
        {
        UXSwipeAction* a = self.swipeActionAt(row, leading != (i32)0, k);
        return a == (UXSwipeAction*)0 ? (u8*)"" : a.title;
        }
    i32 nativeSwipeColor(i32 row, i32 leading, i32 k)
        {
        UXSwipeAction* a = self.swipeActionAt(row, leading != (i32)0, k);
        return a == (UXSwipeAction*)0 ? (i32)0 : a.rgb;
        }
    i32 nativeSwipeStyle(i32 row, i32 leading, i32 k)
        {
        UXSwipeAction* a = self.swipeActionAt(row, leading != (i32)0, k);
        return a != (UXSwipeAction*)0 && a.destructive ? (i32)1 : (i32)0;
        }
    void nativeSwipeChose(i32 row, i32 leading, i32 k)
        {
        if (swipeAsked == reloads)
            {
            self.chooseSwipeAction(row, leading != (i32)0, k);
            }
        }
    // ---- context menus ---------------------------------------------------------------------------------
    // The row's context menu, from the data source (menuForRow); 0 for none.  An outline asks its own.
    UXMenu* rowMenu(i32 row)
        {
        if (dataSource == (UXTableDataSource*)0 || row < (i32)0 || row >= nrows)
            {
            return (UXMenu*)0;
            }
        callback f UXMenu*(UXTableView * t, i32 row) = &dataSource.menuForRow;
        if (!f)
            {
            return (UXMenu*)0;
            }
        return f(self, row);
        }
    // Show row r's context menu at (x, y) in the window's content, as a secondary click (or a long press)
    // does: the row is selected first unless it is in the selection already, so the menu acts on what it
    // shows.  The row's menu (menuForRow), else its swipe actions as the menu.  True when the table had a
    // menu for the row (whether or not an item was picked).
    bool showRowMenu(i32 r, i32 x, i32 y)
        {
        return self.showRowMenuOr(r, x, y, true);
        }
    // A long press on a row where the platform swipes (iOS, Android): the row's own menu only, so a row
    // with swipe actions and no menu keeps the long press for the platform (and its swipe).
    bool pressRowMenu(i32 r, i32 x, i32 y)
        {
        return self.showRowMenuOr(r, x, y, false);
        }
    bool showRowMenuOr(i32 r, i32 x, i32 y, bool swipeAsMenu)
        {
        if (r < (i32)0 || r >= nrows || owner == (UXViewTree*)0)
            {
            return false;
            }
        UXMenu* m = self.rowMenu(r);
        bool swipe = swipeAsMenu && m == (UXMenu*)0 && self.hasSwipeActions(r);
        if (m == (UXMenu*)0 && !swipe)
            {
            return false;
            }
        if (!self.isRowSelected(r))
            {
            self.selectRow(r);
            }
        lastMenuRow = r;
        if (m == (UXMenu*)0)
            {
            self.swipeActionsMenu(r, x, y);
            return true;
            }
        m.popUp(owner.winHandle, x, y);
        return true;
        }
    // The selected row's context menu, from the keyboard (the menu key, Shift-F10) or an accessibility
    // "show menu" action: shown at the row's start.  False with no row selected or no menu for it.
    bool showMenuForSelection(void)
        {
        i32 r = selectedRow >= (i32)0 && self.isRowSelected(selectedRow) ? selectedRow : self.selection();
        if (r < (i32)0)
            {
            return false;
            }
        UXRect ab = self.absoluteFrame();
        i32 scrolled = scroll != (UXScrollView*)0 ? scroll.scrollPx() : (i32)0;
        i32 top = (showsHeader ? (i32)headerH : (i32)0) + self.rowTop(r) - scrolled;
        return self.showRowMenu(r, (i32)ab.x + (i32)8, (i32)ab.y + top + self.rowHeightAt(r) / (i32)2);
        }
    // The menu key or Shift-F10 on the table: the selected row's context menu.
    static bool isMenuKey(UXEvent* e)
        {
        return e.key == (u16)UX_KEY_MENU || (e.key == (u16)UX_KEY_F10 && ((u16)e.modifiers & (u16)UX_MOD_SHIFT) != (u16)0);
        }
    void keyDown(UXEvent* e)
        {
        if (UXTableView.isMenuKey(e) && self.showMenuForSelection())
            {
            return;
            }
        if (inNativeKey)
            {
            nativeKeyDeclined = true; // not taken: the native table goes on with it
            return;
            }
        super.keyDown(e);
        }
    // The table becomes its window's first responder (a click on one of its rows): its delegate's
    // tableKey and keyDown hear the keys from then on.
    void takeKeyboard(void)
        {
        if (owner == (UXViewTree*)0 || owner.winHandle == (i32)0 || gApp == (UXApplication*)0)
            {
            return;
            }
        UXWindow* w = gApp.windowWithHandle(owner.winHandle);
        if (w != (UXWindow*)0 && w.firstResponder != (UXResponder*)self)
            {
            w.makeFirstResponder((UXResponder*)self);
            }
        }
    // A table takes the keyboard (a click on it gives it the keys, as a list on every platform), so its
    // delegate's tableKey and keyDown hear them where the table is drawn, or the platform's list does not
    // take keys itself.
    bool acceptsFirstResponder(void)
        {
        return true;
        }
    // A key the window gives the table (a drawn table, or one the window has as first responder): the app's
    // hook first, then keyDown.
    bool keyPreview(UXEvent* e)
        {
        return self.appTakesKey(e);
        }
    // The app's own key hook: the delegate's tableKey (an outline asks its source's outlineKey).
    bool appTakesKey(UXEvent* e)
        {
        if (delegate == (UXTableDelegate*)0)
            {
            return false;
            }
        callback f bool(UXTableView * t, UXEvent * e) = &delegate.tableKey;
        return f && f(self, e);
        }
    // A key at the native table, which has the keyboard: the app's hook, then keyDown (a subclass may take
    // it there); true when either took it, so the platform does nothing more with it.
    bool nativeKey(i32 key, i32 mods)
        {
        UXEvent* e = new UXEvent();
        e.kind = (u8)UXEventKeyDown;
        e.key = (u16)key;
        e.modifiers = (u16)mods;
        if (self.appTakesKey(e))
            {
            return true;
            }
        inNativeKey = true;
        nativeKeyDeclined = false;
        self.keyDown(e);
        inNativeKey = false;
        return !nativeKeyDeclined;
        }

    // Scroll the least that brings row r fully into view (nothing when it already is).  A native table is
    // scrolled by its own control the next time the window is drawn; a drawn one at once.  Selecting a row
    // from code does not scroll by itself.
    void scrollRowToVisible(i32 r)
        {
        if (r < (i32)0 || r >= nrows)
            {
            return;
            }
        callback nt i32(void) = &gDriver.tablesNative;
        if (gDriver != (UXViewDriver*)0 && nt && nt() != (i32)0)
            {
            nativeScrollRow = r; // the driver's next pass scrolls the native control
            }
        else if (scroll != (UXScrollView*)0)
            {
            i32 top = self.rowTop(r);
            i32 bottom = top + self.rowHeightAt(r);
            i32 now = scroll.scrollPx();
            i32 view = scroll.viewportPx();
            if (top < now)
                {
                scroll.scrollTo(top);
                }
            else if (bottom > now + view)
                {
                scroll.scrollTo(bottom - view);
                }
            }
        self.setNeedsDisplay();
        }
    // For the drivers: the row a native table must bring into view (-1 none), and done.
    i32 nativeScrollTarget(void)
        {
        return nativeScrollRow;
        }
    void clearNativeScroll(void)
        {
        nativeScrollRow = (i32)-1;
        }
    bool hasSwipeActions(i32 row)
        {
        Array<UXSwipeAction>* lead = self.swipeActions(row, true);
        Array<UXSwipeAction>* trail = self.swipeActions(row, false);
        return (lead != (Array<UXSwipeAction>*)0 && lead.count() > (u16)0) || (trail != (Array<UXSwipeAction>*)0 && trail.count() > (u16)0);
        }
    // A secondary click on a row of a native table: its context menu (showRowMenu).  The driver calls it
    // from the table's own right click (or long press) with (x, y) in the window's content.
    bool nativeRowSecondaryClick(i32 row, i32 x, i32 y)
        {
        return self.showRowMenu(row, x, y);
        }
    // The row's swipe actions as a context menu at (x, y), the leading edge's first (the backends that
    // have no swipe: Windows, Linux, macOS); true when one was chosen.
    bool swipeActionsMenu(i32 row, i32 x, i32 y)
        {
        Array<UXSwipeAction>* lead = self.swipeActions(row, true);
        Array<UXSwipeAction>* trail = self.swipeActions(row, false);
        i32 nl = lead == (Array<UXSwipeAction>*)0 ? (i32)0 : (i32)lead.count();
        i32 nt = trail == (Array<UXSwipeAction>*)0 ? (i32)0 : (i32)trail.count();
        callback f i32(i32 handle, pointer titles, pointer flags, i32 n, i32 x, i32 y) = &gDriver.menuPopUp;
        if (!f || nl + nt == (i32)0 || owner == (UXViewTree*)0)
            {
            return false;
            }
        i32 n = nl + nt + (nl > (i32)0 && nt > (i32)0 ? (i32)1 : (i32)0);
        pointer tbuf = malloc((u32)n * (u32)sizeof(pointer));
        u8** titles = (u8**)tbuf;
        i32* flags = new i32[(u32)n];
        i32 j = (i32)0;
        for (i32 k = (i32)0; k < nl; k = k + (i32)1)
            {
            titles[j] = ((UXSwipeAction* ?)lead.get((u32)k)).title;
            flags[j] = (i32)0;
            j = j + (i32)1;
            }
        if (nl > (i32)0 && nt > (i32)0)
            {
            titles[j] = (u8*)"-";
            flags[j] = (i32)1; // a separator between the two edges
            j = j + (i32)1;
            }
        for (i32 k = (i32)0; k < nt; k = k + (i32)1)
            {
            titles[j] = ((UXSwipeAction* ?)trail.get((u32)k)).title;
            flags[j] = (i32)0;
            j = j + (i32)1;
            }
        i32 pick = f(owner.winHandle, tbuf, (pointer)flags, n, x, y);
        free(tbuf);
        if (pick < (i32)0 || pick >= n)
            {
            return false;
            }
        if (pick < nl)
            {
            self.chooseSwipeAction(row, true, pick);
            }
        else
            {
            i32 tk = pick - nl - (nl > (i32)0 ? (i32)1 : (i32)0);
            if (tk < (i32)0)
                {
                return false;
                }
            self.chooseSwipeAction(row, false, tk);
            }
        return true;
        }
    // The drawn table: a row dragged sideways past 40 px shows that edge's actions as buttons over the
    // row's end; a press on one chooses it, and a press anywhere else in the table puts them away.
    void showSwipeActions(i32 row, bool leading)
        {
        Array<UXSwipeAction>* a = self.swipeActions(row, leading);
        if (a == (Array<UXSwipeAction>*)0 || a.count() == (u16)0 || owner == (UXViewTree*)0)
            {
            return;
            }
        UXTableRow* rv = self.rowView(row);
        if (rv == (UXTableRow*)0)
            {
            return;
            }
        self.hideSwipeActions();
        swipeStrip = new UXSwipeStrip();
        swipeStrip.table = self;
        swipeStrip.row = row;
        swipeStrip.leading = leading;
        swipeStrip.actions = a;
        UXRect rf = rv.frame();
        i32 w = (i32)a.count() * (i32)UX_SWIPE_W;
        i32 x = leading ? (i32)0 : (i32)rf.w - w;
        rv.addSubview(swipeStrip, UXGeom.make((i16)x, (i16)0, (i16)w, rf.h));
        swipeStrip.setNeedsDisplay();
        }
    void hideSwipeActions(void)
        {
        if (swipeStrip != (UXSwipeStrip*)0)
            {
            swipeStrip.setHidden(true);
            swipeStrip.setNeedsDisplay();
            swipeStrip.removeFromSuperview();
            swipeStrip = (UXSwipeStrip*)0;
            }
        }
    bool swipeActionsShown(void)
        {
        return swipeStrip != (UXSwipeStrip*)0;
        }

    // ---- pull to refresh ----------------------------------------------------------------------
    // Pull to refresh, as a mail list has: the user pulls the list down from its top, the table calls
    // c and shows that it is refreshing until endRefreshing.  Native on iOS (UIRefreshControl) and
    // Android; on a drawn table (the web, GEM) a drag down from the top past 60 px; the desktops'
    // native tables have no such gesture (an app refreshes from a command there).
    void setOnRefresh(callback c void(UXTableView* sender))
        {
        onRefresh = c;
        }
    bool hasRefresh(void)
        {
        return onRefresh != (callback void(UXTableView * sender))0;
        }
    bool isRefreshing(void)
        {
        return refreshing;
        }
    // Show the refresh as running, from the app (no callback).
    void beginRefreshing(void)
        {
        self.showRefreshing(true);
        }
    void endRefreshing(void)
        {
        self.showRefreshing(false);
        }
    void showRefreshing(bool on)
        {
        refreshing = on;
        callback f void(i32 handle, i32 node, i32 on) = &gDriver.tableSetRefreshing;
        if (f) // (nested: a callback is never an operand of && here, wasm32 misreads one, #1123)
            {
            if (refreshWin >= (i32)0)
                {
                f(refreshWin, refreshNode, on ? (i32)1 : (i32)0);
                return;
                }
            }
        if (owner == (UXViewTree*)0)
            {
            return;
            }
        if (on && refreshStrip == (UXRefreshStrip*)0)
            {
            refreshStrip = new UXRefreshStrip();
            self.addSubview(refreshStrip, UXGeom.make((i16)0, (i16)0, self.frame().w, (i16)22));
            }
        if (refreshStrip != (UXRefreshStrip*)0)
            {
            refreshStrip.setHidden(!on);
            }
        self.setNeedsDisplay();
        }
    // The user pulled: refreshing, and the app hears it.
    void startRefresh(void)
        {
        if (refreshing || !self.hasRefresh())
            {
            return;
            }
        self.showRefreshing(true);
        if (onRefresh)
            {
            onRefresh(self);
            }
        }
    // The driver's native table does the gesture: where it lives, and that the user pulled.
    i32 nativeHasRefresh(void)
        {
        return self.hasRefresh() ? (i32)1 : (i32)0;
        }
    void nativeAttachRefresh(i32 handle, i32 node)
        {
        refreshWin = handle;
        refreshNode = node;
        }
    void nativeRefreshStarted(void)
        {
        if (refreshing || !self.hasRefresh())
            {
            return;
            }
        refreshing = true;
        if (onRefresh)
            {
            onRefresh(self);
            }
        }
    bool refreshIsNative(void)
        {
        callback f i32(void) = &gDriver.tableRefreshNative;
        if (!f) // (a callback is never an operand of && here: wasm32 misreads one, #1123)
            {
            return false;
            }
        return f() != (i32)0;
        }

    // ---- row heights: one for all (rowHeight), or each its own (heightOfRow) -------------------
    // The height of row r as the data source (or a subclass, from its items) gives it, else rowHeight.
    i32 heightFor(i32 r)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return (i32)rowHeight;
            }
        callback f i16(UXTableView * t, i32 row) = &dataSource.heightOfRow;
        return f ? (i32)f(self, r) : (i32)rowHeight;
        }
    bool variableHeights(void)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return false;
            }
        callback f i16(UXTableView * t, i32 row) = &dataSource.heightOfRow;
        return f ? true : false;
        }
    // Each row's top, from the heights (when they vary); recomputed on every reload.
    void computeRowTops(void)
        {
        minRowH = (i32)rowHeight;
        if (!self.variableHeights())
            {
            return;
            }
        if (rowTopsCap < nrows + (i32)1)
            {
            if (rowTops != (i32*)0)
                {
                free((pointer)rowTops);
                }
            rowTopsCap = nrows + (i32)64;
            rowTops = (i32*)malloc((u32)rowTopsCap * (u32)4);
            }
        i32 y = (i32)0;
        for (i32 r = (i32)0; r < nrows; r = r + (i32)1)
            {
            rowTops[r] = y;
            i32 h = self.heightFor(r);
            h = h > (i32)0 ? h : (i32)1;
            minRowH = r == (i32)0 || h < minRowH ? h : minRowH;
            y = y + h;
            }
        rowTops[nrows] = y;
        }
    i32 rowTop(i32 r)
        {
        if (rowTops != (i32*)0 && self.variableHeights() && r >= (i32)0 && r <= nrows)
            {
            return rowTops[r];
            }
        return r * (i32)rowHeight;
        }
    i32 rowHeightAt(i32 r)
        {
        if (rowTops != (i32*)0 && self.variableHeights() && r >= (i32)0 && r < nrows)
            {
            return rowTops[r + (i32)1] - rowTops[r];
            }
        return (i32)rowHeight;
        }
    i32 documentHeight(void)
        {
        return self.rowTop(nrows);
        }
    // The row whose band holds content-y (a binary search when the heights vary).
    i32 rowAtContentY(i32 y)
        {
        if (!self.variableHeights() || rowTops == (i32*)0)
            {
            return y / (i32)rowHeight;
            }
        i32 lo = (i32)0;
        i32 hi = nrows - (i32)1;
        while (lo < hi)
            {
            i32 mid = (lo + hi + (i32)1) / (i32)2;
            if (rowTops[mid] <= y)
                {
                lo = mid;
                }
            else
                {
                hi = mid - (i32)1;
                }
            }
        return lo;
        }
    // A cell's view or styled text, as the data source (or a subclass, from its items) gives them.
    UXView* cellViewFor(i32 r, i32 c, UXView* reuse)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return (UXView*)0;
            }
        callback f UXView*(UXTableView * t, i32 row, i32 col, UXView * reuse) = &dataSource.viewForCell;
        return f ? f(self, r, c, reuse) : (UXView*)0;
        }
    AttributedString* cellRichFor(i32 r, i32 c)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return (AttributedString*)0;
            }
        callback f AttributedString*(UXTableView * t, i32 row, i32 col) = &dataSource.attributedValueForCell;
        return f ? f(self, r, c) : (AttributedString*)0;
        }
    // ---- for a native table: which cells draw themselves, drawing one, a row's height ------------
    UXTableCell* shadowCell(i32 r, i32 c)
        {
        UXTableRow* rv = self.rowView(r);
        if (rv == (UXTableRow*)0 || c < (i32)0 || c >= (i32)rv.subviews.count())
            {
            return (UXTableCell*)0;
            }
        return (UXTableCell* ?)rv.subviews.get((u32)c);
        }
    // Accessibility: a native table (nativeShown, set by the backend that made it) exposes its cells
    // itself, each read as its cell view's words (or its text): the window does not walk its rows.
    bool nativeShown;
    bool accessibilityOwnsChildren(void)
        {
        return nativeShown;
        }
    u8* nativeCellAccessibility(i32 r, i32 c)
        {
        UXTableCell* cell = self.shadowCell(r, c);
        if (cell == (UXTableCell*)0)
            {
            return (u8*)0;
            }
        if (cell.custom != (UXView*)0)
            {
            return cell.custom.accessibilityText();
            }
        return cell.text;
        }
    // 1 when the cell has a view or styled text, which the native table draws through the toolkit.
    i32 nativeCellIsDrawn(i32 r, i32 c)
        {
        UXTableCell* cell = self.shadowCell(r, c);
        return cell != (UXTableCell*)0 && (cell.custom != (UXView*)0 || cell.rich != (AttributedString*)0) ? (i32)1 : (i32)0;
        }
    // Draw the cell's view (or styled text) into the native cell's surface, w x h.
    // For a cell's own view, in its drawRect: whether the row it is drawn in is selected, and whether
    // that selection is emphasised (white text on the accent colour) or pale (the usual text).
    static bool drawingRowSelected(void)
        {
        return gUXCellRowSelected;
        }
    static bool drawingRowEmphasized(void)
        {
        return gUXCellRowEmphasized;
        }
    // A native cell drawn with its row's state as the platform has it (state: 1 selected, 2 emphasised).
    void nativeDrawCellIn(i32 r, i32 c, i32 w, i32 h, i32 state)
        {
        gUXCellRowSelected = (state & (i32)1) != (i32)0;
        gUXCellRowEmphasized = (state & (i32)2) != (i32)0;
        self.nativeDrawCell(r, c, w, h);
        gUXCellRowSelected = false;
        gUXCellRowEmphasized = false;
        }
    void nativeDrawCell(i32 r, i32 c, i32 w, i32 h)
        {
        UXTableCell* cell = self.shadowCell(r, c);
        if (cell != (UXTableCell*)0)
            {
            // the cell's view is laid out at the native cell's size (the toolkit sizes its columns)
            UXRect f = cell.frame();
            if ((i32)f.w != w || (i32)f.h != h)
                {
                owner.setFrameOf(cell.index, UXGeom.make(f.x, f.y, (i16)w, (i16)h));
                if (cell.custom != (UXView*)0)
                    {
                    owner.setFrameOf(cell.custom.index, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)h));
                    }
                }
            ux_draw_node_surface(owner, (i32)cell.index, w, h);
            }
        }
    // A row's own height (the data source's, or the one the app set), or 0 for the toolkit's own.
    i32 nativeRowHeight(i32 r)
        {
        return self.variableHeights() || rowHeightSet ? self.rowHeightAt(r) : (i32)0;
        }
    // A cell's icons, from the data source (iconsForCell); 0 for none.
    Array<UXCellIcon>* cellIconsFor(i32 r, i32 c)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return (Array<UXCellIcon>*)0;
            }
        callback f Array<UXCellIcon>*(UXTableView * t, i32 row, i32 col) = &dataSource.iconsForCell;
        if (!f)
            {
            return (Array<UXCellIcon>*)0;
            }
        Array<UXCellIcon>* a = f(self, r, c);
        return a != (Array<UXCellIcon>*)0 && a.count() > (u16)0 ? a : (Array<UXCellIcon>*)0;
        }
    // Fill a cell's custom view or styled text for row r (the plain text stays the fallback).  A cell
    // with icons (and no view of its own) is a UXIconCellView: its text and icons, drawn by the toolkit
    // into the native cell as any cell view is, and read with the icons' words.
    void configureCellContent(UXTableCell* cell, i32 r, i32 c)
        {
        UXIconCellView* had = (UXIconCellView* ?)cell.custom;
        UXView* own = self.cellViewFor(r, c, had != (UXIconCellView*)0 ? (UXView*)0 : cell.custom);
        Array<UXCellIcon>* ic = own == (UXView*)0 ? self.cellIconsFor(r, c) : (Array<UXCellIcon>*)0;
        if (ic != (Array<UXCellIcon>*)0)
            {
            UXIconCellView* iv = had != (UXIconCellView*)0 ? had : new UXIconCellView();
            iv.setContent(dataSource.valueForCell(self, r, c), ic);
            cell.setCustom(iv);
            cell.rich = (AttributedString*)0;
            return;
            }
        cell.setCustom(own);
        cell.rich = cell.custom == (UXView*)0 ? self.cellRichFor(r, c) : (AttributedString*)0;
        }

    // Scrolling lives in the UXScrollView the table sits in (clip + bar + wheel/arrows/thumb): the
    // rows are its document, sized to nrows*rowHeight, and it moves the document under a pinned header.

    // ---- the three hooks a subclass overrides --------------------------------
    // UXOutlineView is a table whose row list is DERIVED from a tree, so it needs to say
    // how many rows there are, what class a row is, and what goes in the cells.  Nothing
    // else about a table changes — which is why an outline gets scrolling, hit-testing,
    // selection and pruning without a line of new code for any of them.
    //
    // Always called through `self.` — a bare self-call is devirtualised by xtc today
    // (spikes/XTC-BUGS.md, bug B) and would silently run THIS implementation, not the
    // override.

    i32 countRows(void)
        {
        if (dataSource == (UXTableDataSource*)0)
            {
            return (i32)0;
            }
        return dataSource.numberOfRows(self);
        }

    UXTableRow* newRow(void)
        {
        return new UXTableRow();
        }
    // The cell class for a column — a subclass (UXOutlineView) overrides column 0 for its disclosure
    // cell.  Called from ensureRows so the pooled cells are the right type from creation.
    UXTableCell* newCell(i32 col)
        {
        return new UXTableCell();
        }

    // Fill row `r`'s cells.  The table lays them out by column and asks the datasource.
    void configureRow(UXTableRow* rv, i32 r)
        {
        i32 ncols = (i32)columns.count();
        i16 cx = (i16)0;
        for (i32 c = (i32)0; c < ncols; c++)
            {
            UXTableColumn* col = (UXTableColumn* ?)columns.get((u32)c);
            UXTableCell* cell = (UXTableCell* ?)rv.subviews.get((u32)c);
            // one column fills the table's visible width, whatever width it was added with
            i16 cw = ncols == (i32)1 && rv.frame().w > (i16)0 ? rv.frame().w : col.width;
            owner.setFrameOf(cell.index, UXGeom.make(cx, (i16)0, cw, (i16)self.rowHeightAt(r)));
            cell.text = dataSource.valueForCell(self, r, c); // custom-drawn; NOT copied
            self.configureCellContent(cell, r, c);
            cx = (i16)(cx + col.width);
            }
        }

    // ---- reload: REUSE the row objects, never remove them ---------------------
    //
    // A GEM tree is a flat array whose indices are referenced by every ob_next / ob_head /
    // ob_tail in it, so deleting an object is not a local operation. An outline view
    // re-derives its row list on every expand and collapse, and rebuilding the objects each
    // time would leak a slot per row, for ever.
    //
    // So rows are POOLED: they are created once, reused with new contents, and the surplus
    // is hidden with OF_HIDETREE (which objc_draw and objc_find both honour, so a hidden row
    // is neither drawn nor hit). That is AppKit's cell reuse, arrived at from the other
    // direction — not as an optimisation, but because the tree will not let us do otherwise.
    // Create the column-title header once, spanning the table width at the top.
    // Whether the column-title strip shows (a source list has none).
    void setShowsHeader(bool on)
        {
        showsHeader = on;
        if (header != (UXTableHeader*)0)
            {
            header.setHidden(!on);
            scroll.setHeaderView(header, on ? headerH : (i16)0);
            }
        self.setNeedsDisplay();
        }
    // Stripes on every other row, where the platform draws them (AppKit; on by default, as before).  A
    // mail client's sidebar and message list want none.
    void setAlternatingRows(bool on)
        {
        alternatingRows = on;
        self.setNeedsDisplay();
        }
    bool nativeAlternatingRows(void)
        {
        return alternatingRows;
        }
    bool showsHeaderStrip(void)
        {
        return showsHeader;
        }
    void ensureHeader(void)
        {
        if (header != (UXTableHeader*)0)
            {
            return;
            }
        header = new UXTableHeader();
        header.table = self;
        // The header is the scroller's PINNED strip (it does not scroll with the rows).  It lives in the
        // table (not the document), spanning the width above the viewport.
        self.addSubview(header, UXGeom.make((i16)0, (i16)0, self.frame().w, headerH));
        owner.setClipsOf(header.index, true);
        header.setAutoresizeMask((i32)UX_FLEX_WIDTH);
        header.setHidden(!showsHeader);
        scroll.setHeaderView(header, showsHeader ? headerH : (i16)0);
        }

    // A backend with a NATIVE list (Win32 SysListView32, AppKit NSTableView) fills it from this
    // datasource ONCE, when it realizes the control — the toolkit's row views are a shadow it does
    // not read.  So record that the data moved on, and let realizeTree refill on the next display.
    // GEM draws the rows itself and never looks at this.
    bool nativeNeedsReload(void)
        {
        return nativeReload;
        }
    void clearNativeReload(void)
        {
        nativeReload = false;
        }

    void reloadData(void)
        {
        nativeReload = true;
        reloads = reloads + (i32)1;
        nrows = self.countRows();
        self.computeRowTops();
        self.ensureHeader();
        // A reload drops the selection: after it a row number may name another row.  A native list is
        // told (it would keep the old number highlighted, over whatever row stands there now); the
        // delegate is not, since the app asked for the reload.
        if (picked.count() > (u32)0 || selectedRow >= (i32)0)
            {
            nativeSelDirty = true;
            }
        picked = new IndexSet();
        self.refillRows();

        // Tell the scroller how tall the document is; it clips + shows/hides its bar, clamps any
        // now-out-of-range scroll, and has the rows that show placed (placeRows).
        scroll.setLineHeight(rowHeight);
        scroll.setDocumentHeight(self.documentHeight());

        selectedRow = (i32)-1; // the row that was selected may no longer be the same row
        self.setNeedsDisplay();
        }

    // How many row objects the table needs: what its viewport can show, and some above and below.
    i32 rowsWanted(void)
        {
        i32 h = minRowH > (i32)0 ? minRowH : (i32)16;
        i32 show = scroll.viewportPx() / h + (i32)8;
        i32 n = show < (i32)UX_TABLE_ROWS ? (i32)UX_TABLE_ROWS : (show > (i32)UX_TABLE_ROWS_MOST ? (i32)UX_TABLE_ROWS_MOST : show);
        return n < nrows ? n : nrows;
        }

    // The object that shows row r, filled for it (0: no such row).
    UXTableRow* rowView(i32 r)
        {
        if (r < (i32)0 || r >= nrows || scroll == (UXScrollView*)0)
            {
            return (UXTableRow*)0;
            }
        self.ensureRows(self.rowsWanted());
        UXTableRow* rv = (UXTableRow* ?)rows.get((u32)(r % builtRows));
        if (rv.row == r)
            {
            return rv;
            }
        if (swipeStrip != (UXSwipeStrip*)0 && swipeStrip.row == rv.row)
            {
            self.hideSwipeActions();
            }
        rv.row = r;
        owner.setFrameOf(rv.index, UXGeom.make((i16)0, self.rowPlace(r), scroll.document().frame().w, (i16)self.rowHeightAt(r)));
        owner.setHiddenOf(rv.index, false);
        owner.setSelectedOf(rv.index, picked.containsIndex(r));
        self.configureRow(rv, r);
        return rv;
        }

    // Where row r is in the scroller's document.  A document drawn in parts holds only what shows; under a
    // native table the rows are never drawn in place, so one past 16 bits may stay at the top.
    i16 rowPlace(i32 r)
        {
        i32 y = self.rowTop(r) - (scroll.inParts() ? scroll.scrollPx() : (i32)0);
        return y > (i32)-32000 && y < (i32)32000 ? (i16)y : (i16)0;
        }

    // What the rows show is out of date: fill the first ones now, the others when they are asked for.
    void refillRows(void)
        {
        self.hideSwipeActions();
        self.ensureRows(self.rowsWanted());
        for (i32 i = (i32)0; i < builtRows; i++)
            {
            UXTableRow* rv = (UXTableRow* ?)rows.get((u32)i);
            rv.row = (i32)-1;
            owner.setHiddenOf(rv.index, true);
            }
        for (i32 r = (i32)0; r < builtRows && r < nrows; r++)
            {
            self.rowView(r);
            }
        self.placeRows();
        }

    // The rows of a table the toolkit draws: those in the viewport and a few around them, each at its
    // place there; the others are hidden.
    void placeRows(void)
        {
        if (scroll == (UXScrollView*)0 || !scroll.inParts() || builtRows == (i32)0 || nrows == (i32)0)
            {
            return;
            }
        i32 off = scroll.scrollPx();
        i32 first = self.rowAtContentY(off) - (i32)2;
        first = first < (i32)0 ? (i32)0 : first;
        i32 last = first - (i32)1; // the last one placed
        self.ensureRows(self.rowsWanted());
        while (last + (i32)1 < nrows && last + (i32)1 < first + builtRows && self.rowTop(last + (i32)1) < off + scroll.viewportPx())
            {
            last = last + (i32)1;
            UXTableRow* rv = self.rowView(last);
            owner.setFrameOf(rv.index, UXGeom.make((i16)0, self.rowPlace(last), scroll.document().frame().w, (i16)self.rowHeightAt(last)));
            owner.setHiddenOf(rv.index, false);
            }
        for (i32 i = (i32)0; i < builtRows; i++)
            {
            UXTableRow* rv = (UXTableRow* ?)rows.get((u32)i);
            if (rv.row < first || rv.row > last)
                {
                owner.setHiddenOf(rv.index, true);
                }
            }
        }

    // Create row objects (and their cells) up to `want`, reusing everything already built.  More of them
    // give each row another object: all are filled again.
    void ensureRows(i32 want)
        {
        if (want <= builtRows)
            {
            return;
            }
        i32 ncols = (i32)columns.count();
        UXView* docv = scroll.document();
        for (i32 i = builtRows; i < want; i++)
            {
            UXTableRow* rv = self.newRow();
            rv.table = self;
            docv.addSubview(rv, UXGeom.make((i16)0, (i16)0, docv.frame().w, rowHeight));

            // A row clips its children: a cell whose text overruns its column is cut at the
            // column edge rather than scribbling over the next one — and, more importantly,
            // an off-screen row costs ONE rect test instead of a walk through all its cells.
            owner.setClipsOf(rv.index, true);

            for (i32 c = (i32)0; c < ncols; c++)
                {
                UXTableCell* cell = self.newCell(c);
                rv.addSubview(cell, UXGeom.make((i16)0, (i16)0, (i16)8, rowHeight));
                }
            rows.add(rv);
            }
        builtRows = want;
        for (i32 i = (i32)0; i < builtRows; i++)
            {
            UXTableRow* rv = (UXTableRow* ?)rows.get((u32)i);
            rv.row = (i32)-1;
            owner.setHiddenOf(rv.index, true);
            }
        }

    // Set one row's OS_SELECTED state and repaint ONLY that row.  Selection lives in the object's
    // own state, so it survives a redraw and a future themed row slice would pick it up unchanged.
    bool nativeSelectionNeedsPush(void)
        {
        return nativeSelDirty;
        }
    void clearNativeSelectionPush(void)
        {
        nativeSelDirty = false;
        }
    // Fill `out` with the selected rows, for a driver pushing them into a native list.
    i32 selectedRowList(i32* out, i32 max)
        {
        i32 n = (i32)0;
        for (i32 r = (i32)0; r < nrows && n < max; r = r + (i32)1)
            {
            if (self.isRowSelected(r))
                {
                out[n] = r;
                n = n + (i32)1;
                }
            }
        return n;
        }

    void setRowSelected(i32 r, bool on)
        {
        if (r < (i32)0 || r >= nrows)
            {
            return;
            }
        nativeSelDirty = true;
        if (on)
            {
            picked.addIndex(r);
            }
        else
            {
            picked.removeIndex(r);
            }
        UXTableRow* rv = builtRows > (i32)0 ? (UXTableRow* ?)rows.get((u32)(r % builtRows)) : (UXTableRow*)0;
        if (rv != (UXTableRow*)0 && rv.row == r)
            {
            owner.setSelectedOf(rv.index, on);
            rv.setNeedsDisplay();
            }
        }
    // Clear every selected row (multi-select may have more than one).
    void deselectAllRows(void)
        {
        nativeSelDirty = nativeSelDirty || picked.count() > (u32)0;
        picked = new IndexSet();
        for (i32 i = (i32)0; i < builtRows; i++)
            {
            UXTableRow* rv = (UXTableRow* ?)rows.get((u32)i);
            if (owner.selectedOf(rv.index))
                {
                owner.setSelectedOf(rv.index, false);
                rv.setNeedsDisplay();
                }
            }
        }

    // The delegate method is OPTIONAL, so it cannot be called directly — take it as a bound method
    // and test it: `if (f)` is false both when the delegate never implemented it AND when it has been
    // deallocated (the `weak:` receiver zeroes).  `row` is the anchor (the last row touched).
    void fireSelectionChanged(i32 row)
        {
        if (delegate != (UXTableDelegate*)0)
            {
            callback f void(UXTableView * t, i32 row) = &delegate.tableSelectionDidChange;
            if (f)
                {
                f(self, row);
                }
            }
        }

    // Replace the whole selection with row r (a plain click, and the single-select path).
    void selectRow(i32 r)
        {
        // no change in the model; the native list is told again all the same (it may not have the row
        // yet, or have dropped it), on the next display
        if (self.selectedCount() == (i32)1 && r >= (i32)0 && self.isRowSelected(r))
            {
            nativeSelDirty = true;
            self.setNeedsDisplay();
            return;
            }
        self.deselectAllRows();
        selectedRow = r;
        self.setRowSelected(r, true);
        self.fireSelectionChanged(r);
        }

    // Toggle row r in/out of the set, keeping the rest (ctrl-click).
    void toggleRow(i32 r)
        {
        if (r < (i32)0 || r >= nrows)
            {
            return;
            }
        bool now = !self.isRowSelected(r);
        self.setRowSelected(r, now);
        selectedRow = now ? r : (i32)-1; // the anchor follows the last row added
        self.fireSelectionChanged(r);
        }

    // Select the contiguous range from the anchor to r, dropping the rest (shift-click).
    void extendSelectionTo(i32 r)
        {
        if (r < (i32)0 || r >= nrows)
            {
            return;
            }
        i32 a = selectedRow >= (i32)0 ? selectedRow : r;
        i32 lo = a < r ? a : r;
        i32 hi = a < r ? r : a;
        self.deselectAllRows();
        for (i32 i = lo; i <= hi; i++)
            {
            self.setRowSelected(i, true);
            }
        self.fireSelectionChanged(r);
        }

    // Which row is under a window-local y (accounting for the header + scroll); clamped to the list so a
    // drag PAST the top/bottom pins to the first/last row rather than selecting nothing.
    i32 rowAtWindowY(i16 wy)
        {
        if (scroll == (UXScrollView*)0 || nrows <= (i32)0)
            {
            return (i32)-1;
            }
        // The document is MOVED by -scrollOffset, so its absolute y already encodes the scroll: a row's
        // content-y is just the pointer minus the document's top.
        i32 contentY = (i32)wy - (i32)scroll.document().absoluteFrame().y + (scroll.inParts() ? scroll.scrollPx() : (i32)0);
        i32 row = contentY >= (i32)0 ? self.rowAtContentY(contentY) : (i32)0;
        if (contentY < (i32)0)
            {
            row = (i32)0;
            }
        if (row < (i32)0)
            {
            row = (i32)0;
            }
        if (row >= nrows)
            {
            row = nrows - (i32)1;
            }
        return row;
        }

    // After a plain press on a row, track the drag: while the button is held, follow the pointer and
    // extend (multi) or move (single) the selection to the row under it.  Modal — the GEM event model
    // has no async motion, so we loop the driver's drag-step until release.  Native tables (win32/mac)
    // return 0 from trackDragStep on the first call, so this is a no-op there (they drag themselves).
    void beginDragSelect(void)
        {
        i32 x = (i32)0;
        i32 y = (i32)0;
        // pull to refresh on a drawn table: a drag down from the very top, past 60 px, refreshes on release
        bool canPull = self.hasRefresh() && !refreshing && !self.refreshIsNative() && scroll != (UXScrollView*)0 &&
                       scroll.scrollPx() == (i32)0;
        i32 startY = (i32)-1;
        bool pulled = false;
        i32 startX = (i32)-1;
        i32 swipeRow = (i32)-1;
        i32 swipeDx = (i32)0;
        bool hadStrip = swipeStrip != (UXSwipeStrip*)0;
        self.hideSwipeActions();
        i32 began = reloads;
        while (gDriver.trackDragStep(&x, &y) != (i32)0)
            {
            if (reloads != began)
                {
                continue; // the rows are others now: followed to its end, and nothing more
                }
            if (startX < (i32)0)
                {
                startX = x;
                swipeRow = self.rowAtWindowY((i16)y);
                }
            swipeDx = x - startX;
            i32 sdy = startY >= (i32)0 ? y - startY : (i32)0;
            if ((swipeDx > (i32)40 || swipeDx < (i32)-40) && (sdy < (i32)20 && sdy > (i32)-20))
                {
                continue; // a sideways drag: a swipe, not a selection sweep
                }
            if (canPull)
                {
                if (startY < (i32)0)
                    {
                    startY = y;
                    }
                if (y - startY > (i32)60)
                    {
                    pulled = true;
                    }
                }
            i32 row = self.rowAtWindowY((i16)y);
            if (row >= (i32)0)
                {
                // anchor..row contiguous
                if (allowsMultiple)
                    {
                    self.extendSelectionTo(row);
                    }
                // single selection follows
                else
                    {
                    self.selectRow(row);
                    }
                began = reloads; // a reload the selection itself brought about
                }
            // The run loop is parked in trackDragStep, so repaint here to make the sweep LIVE.
            if (gApp != (UXApplication*)0)
                {
                gApp.displayIfNeeded();
                }
            }
        if (reloads != began)
            {
            return;
            }
        if (pulled)
            {
            self.startRefresh();
            }
        else if (!hadStrip && swipeRow >= (i32)0 && (swipeDx < (i32)-40 || swipeDx > (i32)40))
            {
            self.showSwipeActions(swipeRow, swipeDx > (i32)0);
            }
        }

    // Adopt a selection the native backend already made (AppKit's NSTableView owns the click UX):
    // set exactly the rows in list[0..n), anchor on the last, and notify — without echoing back.
    // The native list reporting what the USER did.  Mirror it into the model, then announce it: on
    // this backend the click never reached the toolkit (it arrived as WM_NOTIFY), so without this a
    // recording holds every button press and no sign that a row was ever chosen.  The push flag is
    // cleared, not set — this selection came FROM the control, so it does not need sending back.
    void applyNativeSelection(i32* list, i32 n)
        {
        self.deselectAllRows();
        for (i32 i = (i32)0; i < n; i++)
            {
            self.setRowSelected(list[i], true);
            }
        selectedRow = n > (i32)0 ? list[n - (i32)1] : (i32)-1;
        nativeSelDirty = false; // this selection came FROM the control: nothing to send back
        self.fireSelectionChanged(selectedRow);
        if (gEventTap != (callback void(UXEvent * e))0 && !gInputReplay)
            {
            UXEvent* ev = new UXEvent();
            ev.kind = (u8)UXEventSelected;
            ev.a = (i32)self.index;
            ev.b = selectedRow;
            // The WHOLE set, not just the anchor: a multi-row selection replayed as one row otherwise.
            IndexSet* sel = new IndexSet();
            for (i32 r = (i32)0; r < nrows; r = r + (i32)1)
                {
                if (self.isRowSelected(r))
                    {
                    sel.addIndex(r);
                    }
                }
            ev.data = (Object*)sel;
            gEventTap(ev);
            }
        }
    }

// A row of a table being dragged: what it offers (UXTableDataSource.rowDragTypes, and its text) and,
// on the drop, the data of each type.
class UXTableRowDrag : Object<UXDragSource>
    {
    UXTableView* table;
    i32 row;
    i32 reloads;                   // the table's count when it began
    bool gone(void)
        {
        return table == (UXTableView*)0 || table.reloads != reloads;
        }
    Array<String>* dragTypes(void)
        {
        Array<String>* out = new Array();
        if (self.gone())
            {
            return out;
            }
        UXTableDataSource* ds = table.dataSource;
        if (ds != (UXTableDataSource*)0)
            {
            callback f Array<String>*(UXTableView * t, i32 r) = &ds.rowDragTypes;
            Array<String>* t = f ? f(table, row) : (Array<String>*)0;
            for (u32 i = (u32)0; t != (Array<String>*)0 && i < t.count(); i = i + (u32)1)
                {
                out.add(t.get(i));
                }
            }
        bool hasText = false;
        for (u32 i = (u32)0; i < out.count(); i = i + (u32)1)
            {
            if (UXPasteboard.streq(out.get(i).cString(), (u8*)UX_DRAG_TYPE_TEXT))
                {
                hasText = true;
                }
            }
        if (!hasText && table.rowDragText(row) != (u8*)0)
            {
            out.add(String.withCString((u8*)UX_DRAG_TYPE_TEXT));
            }
        return out;
        }
    u8* dragData(u8* type)
        {
        if (self.gone())
            {
            return (u8*)0;
            }
        u8* d = (u8*)0;
        UXTableDataSource* ds = table.dataSource;
        if (ds != (UXTableDataSource*)0)
            {
            callback f u8*(UXTableView * t, i32 r, u8 * ty) = &ds.rowDragData;
            if (f)
                {
                d = f(table, row, type);
                }
            }
        if (d == (u8*)0 && UXPasteboard.streq(type, (u8*)UX_DRAG_TYPE_TEXT))
            {
            d = table.rowDragText(row); // the text fallback, unless the app gave its own
            }
        return d;
        }
    }
